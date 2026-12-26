package main

import (
	"cmp"
	"encoding/json"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/tunnel/statistic"
)

const (
	usageFileName              = "node_usage.json"
	usagePersistVersion        = 1
	usageSampleInterval        = 5 * time.Second
	usageFlushInterval         = 30 * time.Second
	usageMaxActiveConns        = 4096
	usageNodeHourlyRetention   = 7 * 24 * time.Hour
	usageNodeDailyRetention    = 90 * 24 * time.Hour
	usageNodeDailyMaxDays      = 90
	usageNodeBucketCap         = 128
	usageDomainHourlyRetention = 7 * 24 * time.Hour
	usageDomainDailyRetention  = 30 * 24 * time.Hour
	usageDomainDailyMaxDays    = 30
	usageDomainHourlyCap       = 64
	usageDomainDailyCap        = 200
	usageOtherLabel            = "Other"
	usageUnknownNode           = "UNKNOWN"
	usageUnknownDomain         = "unknown"
)

type trackedConn struct {
	tracker       statistic.Tracker
	node          string
	domain        string
	direct        bool
	lastUp        int64
	lastDown      int64
	joinedAt      time.Time
	seenInManager bool
	misses        int
}

type nodeBucketStat struct {
	Up          int64 `json:"up"`
	Down        int64 `json:"down"`
	Connections int64 `json:"connections"`
	LastSeen    int64 `json:"lastSeen"`
	Direct      bool  `json:"direct,omitempty"`
}

type domainBucketStat struct {
	Up          int64  `json:"up"`
	Down        int64  `json:"down"`
	Connections int64  `json:"connections"`
	LastSeen    int64  `json:"lastSeen"`
	LastNode    string `json:"lastNode,omitempty"`
	Direct      bool   `json:"direct,omitempty"`
}

type persistedUsage struct {
	Version      int                                    `json:"version"`
	Hourly       map[int64]map[string]*nodeBucketStat   `json:"hourly"`
	Daily        map[int64]map[string]*nodeBucketStat   `json:"daily"`
	DomainHourly map[int64]map[string]*domainBucketStat `json:"domainHourly,omitempty"`
	DomainDaily  map[int64]map[string]*domainBucketStat `json:"domainDaily,omitempty"`
}

type usageStore struct {
	mu             sync.Mutex
	homeDir        string
	active         map[string]*trackedConn
	hourly         map[int64]map[string]*nodeBucketStat
	daily          map[int64]map[string]*nodeBucketStat
	domainHourly   map[int64]map[string]*domainBucketStat
	domainDaily    map[int64]map[string]*domainBucketStat
	dirty          bool
	lastFlush      time.Time
	wakeCh         chan struct{}
	stopCh         chan struct{}
	doneCh         chan struct{}
	running        bool
	now            func() time.Time
	isActive       func(id string) bool
	sampleInterval time.Duration
	flushInterval  time.Duration
}

func newUsageStore() *usageStore {
	return &usageStore{
		active:         make(map[string]*trackedConn),
		hourly:         make(map[int64]map[string]*nodeBucketStat),
		daily:          make(map[int64]map[string]*nodeBucketStat),
		domainHourly:   make(map[int64]map[string]*domainBucketStat),
		domainDaily:    make(map[int64]map[string]*domainBucketStat),
		wakeCh:         make(chan struct{}, 1),
		now:            time.Now,
		isActive:       defaultIsTrackerActive,
		sampleInterval: usageSampleInterval,
		flushInterval:  usageFlushInterval,
	}
}

func defaultIsTrackerActive(id string) bool {
	if statistic.DefaultManager == nil {
		return false
	}
	return statistic.DefaultManager.Get(id) != nil
}

var defaultUsageStore = newUsageStore()

func initUsageStore(homeDir string) {
	defaultUsageStore.Init(homeDir)
}

func shutdownUsageStore() {
	defaultUsageStore.Shutdown()
}

func recordUsageJoin(c statistic.Tracker) {
	defaultUsageStore.RecordJoin(c)
}

func handleGetNodeUsage(params *NodeUsageParams) NodeUsageReport {
	if params == nil {
		params = &NodeUsageParams{}
	}
	return defaultUsageStore.QueryNodes(*params)
}

func handleClearNodeUsage(params *ClearNodeUsageParams) bool {
	node := ""
	if params != nil {
		node = params.Node
	}
	defaultUsageStore.ClearNodes(node)
	return true
}

func handleGetDomainUsage(params *DomainUsageParams) DomainUsageReport {
	if params == nil {
		params = &DomainUsageParams{}
	}
	return defaultUsageStore.QueryDomains(*params)
}

func handleClearDomainUsage(params *ClearDomainUsageParams) bool {
	domain := ""
	if params != nil {
		domain = params.Domain
	}
	defaultUsageStore.ClearDomains(domain)
	return true
}

func normalizeDomain(raw string) string {
	return strings.ToLower(strings.TrimSuffix(strings.TrimSpace(raw), "."))
}

func extractDomain(info *statistic.TrackerInfo) string {
	if info == nil || info.Metadata == nil {
		return usageUnknownDomain
	}
	if h := normalizeDomain(info.Metadata.Host); h != "" {
		return h
	}
	if h := normalizeDomain(info.Metadata.SniffHost); h != "" {
		return h
	}
	if info.Metadata.DstIP.IsValid() {
		return normalizeDomain(info.Metadata.DstIP.String())
	}
	return usageUnknownDomain
}

func utcHourTS(t time.Time) int64 {
	return t.UTC().Truncate(time.Hour).Unix()
}

func utcDayTS(t time.Time) int64 {
	return t.UTC().Truncate(24 * time.Hour).Unix()
}

func (s *usageStore) filePathLocked() string {
	if s.homeDir == "" {
		return ""
	}
	return filepath.Join(s.homeDir, usageFileName)
}

func (s *usageStore) signalWake() {
	select {
	case s.wakeCh <- struct{}{}:
	default:
	}
}

func (s *usageStore) Init(homeDir string) {
	s.mu.Lock()
	s.homeDir = homeDir
	s.hourly = make(map[int64]map[string]*nodeBucketStat)
	s.daily = make(map[int64]map[string]*nodeBucketStat)
	s.domainHourly = make(map[int64]map[string]*domainBucketStat)
	s.domainDaily = make(map[int64]map[string]*domainBucketStat)
	s.dirty = false
	s.loadLocked()
	s.compactLocked(s.now())
	s.lastFlush = s.now()
	if !s.running {
		stopCh := make(chan struct{})
		doneCh := make(chan struct{})
		s.stopCh = stopCh
		s.doneCh = doneCh
		s.running = true
		safeGoDetached("usageStore", func() {
			s.loop(stopCh, doneCh)
		})
	}
	s.mu.Unlock()
	s.signalWake()
}

func (s *usageStore) Shutdown() {
	s.mu.Lock()
	var stopCh chan struct{}
	var doneCh chan struct{}
	if s.running {
		stopCh = s.stopCh
		doneCh = s.doneCh
		s.running = false
		s.stopCh = nil
		s.doneCh = nil
	}
	s.mu.Unlock()

	if stopCh != nil {
		close(stopCh)
		<-doneCh
	}

	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, true)
	s.active = make(map[string]*trackedConn)
	s.compactLocked(now)
	if s.dirty {
		s.flushLocked(now)
	}
	s.mu.Unlock()
}

func (s *usageStore) loop(stopCh <-chan struct{}, doneCh chan<- struct{}) {
	defer close(doneCh)

	var sampleTicker *time.Ticker
	var sampleC <-chan time.Time
	var flushTimer *time.Timer
	var flushC <-chan time.Time

	stopSample := func() {
		if sampleTicker != nil {
			sampleTicker.Stop()
			sampleTicker = nil
			sampleC = nil
		}
	}
	stopFlush := func() {
		if flushTimer != nil {
			if !flushTimer.Stop() {
				select {
				case <-flushTimer.C:
				default:
				}
			}
			flushTimer = nil
			flushC = nil
		}
	}
	defer stopSample()
	defer stopFlush()

	syncTimers := func() {
		s.mu.Lock()
		hasActive := len(s.active) > 0
		needFlush := s.dirty && s.homeDir != ""
		var flushWait time.Duration
		if needFlush {
			elapsed := s.now().Sub(s.lastFlush)
			if elapsed < s.flushInterval {
				flushWait = s.flushInterval - elapsed
			}
		}
		s.mu.Unlock()

		if hasActive {
			if sampleTicker == nil {
				sampleTicker = time.NewTicker(s.sampleInterval)
				sampleC = sampleTicker.C
			}
		} else {
			stopSample()
		}

		if needFlush {
			if flushTimer == nil {
				flushTimer = time.NewTimer(flushWait)
				flushC = flushTimer.C
			}
		} else {
			stopFlush()
		}
	}

	syncTimers()
	for {
		select {
		case <-stopCh:
			return
		case <-s.wakeCh:
			syncTimers()
		case <-sampleC:
			s.sampleTick()
			syncTimers()
		case <-flushC:
			stopFlush()
			s.Flush()
			syncTimers()
		}
	}
}

func (s *usageStore) sampleTick() {
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	s.compactLocked(now)
	s.mu.Unlock()
}

func (s *usageStore) RecordJoin(c statistic.Tracker) {
	if c == nil {
		return
	}
	info := c.Info()
	if info == nil {
		return
	}
	id := c.ID()
	leaf := info.Chain.Last()
	if leaf == "" {
		leaf = usageUnknownNode
	}
	direct := statistic.IsDirect(leaf)
	domain := extractDomain(info)
	initUp := info.UploadTotal.Load()
	initDown := info.DownloadTotal.Load()

	s.mu.Lock()
	now := s.now()
	if len(s.active) >= usageMaxActiveConns {
		s.evictActiveLocked(now)
	}
	s.active[id] = &trackedConn{
		tracker:  c,
		node:     leaf,
		domain:   domain,
		direct:   direct,
		lastUp:   initUp,
		lastDown: initDown,
		joinedAt: now,
	}
	hourTS := utcHourTS(now)
	nowUnix := now.Unix()
	s.addNodeDeltaLocked(hourTS, leaf, initUp, initDown, 1, nowUnix, direct)
	s.addDomainDeltaLocked(hourTS, domain, leaf, initUp, initDown, 1, nowUnix, direct)
	s.dirty = true
	s.mu.Unlock()

	s.signalWake()
}

func (s *usageStore) evictActiveLocked(now time.Time) {
	s.sampleActiveLocked(now, true)
	if len(s.active) < usageMaxActiveConns {
		return
	}
	var oldestID string
	var oldestTime time.Time
	first := true
	for id, tc := range s.active {
		if first || tc.joinedAt.Before(oldestTime) {
			oldestID = id
			oldestTime = tc.joinedAt
			first = false
		}
	}
	if !first {
		delete(s.active, oldestID)
	}
}

func (s *usageStore) sampleActiveLocked(now time.Time, dropMissing bool) {
	if len(s.active) == 0 {
		return
	}
	hourTS := utcHourTS(now)
	nowUnix := now.Unix()
	for id, tc := range s.active {
		info := tc.tracker.Info()
		if info != nil {
			curUp := info.UploadTotal.Load()
			curDown := info.DownloadTotal.Load()
			deltaUp := curUp - tc.lastUp
			deltaDown := curDown - tc.lastDown
			if deltaUp < 0 {
				deltaUp = 0
			}
			if deltaDown < 0 {
				deltaDown = 0
			}
			if deltaUp > 0 || deltaDown > 0 {
				tc.lastUp = curUp
				tc.lastDown = curDown
				s.addNodeDeltaLocked(hourTS, tc.node, deltaUp, deltaDown, 0, nowUnix, tc.direct)
				s.addDomainDeltaLocked(hourTS, tc.domain, tc.node, deltaUp, deltaDown, 0, nowUnix, tc.direct)
				s.dirty = true
			}
		}

		if s.isActive(id) {
			tc.seenInManager = true
			tc.misses = 0
			continue
		}
		// DefaultRequestNotify runs right before Manager.Join stores the tracker,
		// so a single miss on an unseen entry may just be that brief window.
		tc.misses++
		if tc.seenInManager || dropMissing || tc.misses >= 2 {
			delete(s.active, id)
		}
	}
}

func (s *usageStore) addNodeDeltaLocked(hourTS int64, node string, up, down, conns, lastSeen int64, direct bool) {
	bucket := s.hourly[hourTS]
	if bucket == nil {
		bucket = make(map[string]*nodeBucketStat)
		s.hourly[hourTS] = bucket
	}
	st := bucket[node]
	if st == nil {
		st = &nodeBucketStat{Direct: direct}
		bucket[node] = st
	}
	st.Up += up
	st.Down += down
	st.Connections += conns
	if lastSeen > st.LastSeen {
		st.LastSeen = lastSeen
	}
	if node == usageOtherLabel {
		st.Direct = false
	} else {
		st.Direct = direct
	}
	if len(bucket) > usageNodeBucketCap {
		capNodeBucket(bucket, usageNodeBucketCap)
	}
}

func (s *usageStore) addDomainDeltaLocked(hourTS int64, domain, node string, up, down, conns, lastSeen int64, direct bool) {
	bucket := s.domainHourly[hourTS]
	if bucket == nil {
		bucket = make(map[string]*domainBucketStat)
		s.domainHourly[hourTS] = bucket
	}
	st := bucket[domain]
	if st == nil {
		st = &domainBucketStat{LastNode: node, Direct: direct}
		bucket[domain] = st
	}
	st.Up += up
	st.Down += down
	st.Connections += conns
	if lastSeen >= st.LastSeen {
		st.LastSeen = lastSeen
		if node != "" {
			st.LastNode = node
		}
		st.Direct = direct
	}
	if domain == usageOtherLabel {
		st.Direct = false
	}
	if len(bucket) > usageDomainHourlyCap {
		capDomainBucket(bucket, usageDomainHourlyCap)
	}
}

func capNodeBucket(bucket map[string]*nodeBucketStat, limit int) {
	if len(bucket) <= limit {
		return
	}
	type item struct {
		name  string
		total int64
		seen  int64
	}
	items := make([]item, 0, len(bucket))
	for name, st := range bucket {
		if name == usageOtherLabel {
			continue
		}
		items = append(items, item{name: name, total: st.Up + st.Down, seen: st.LastSeen})
	}
	slices.SortFunc(items, func(a, b item) int {
		if c := cmp.Compare(b.total, a.total); c != 0 {
			return c
		}
		if c := cmp.Compare(b.seen, a.seen); c != 0 {
			return c
		}
		return cmp.Compare(a.name, b.name)
	})
	keep := limit - 1
	if keep < 0 {
		keep = 0
	}
	if len(items) <= keep {
		return
	}
	other := bucket[usageOtherLabel]
	if other == nil {
		other = &nodeBucketStat{}
		bucket[usageOtherLabel] = other
	}
	other.Direct = false
	for _, it := range items[keep:] {
		st := bucket[it.name]
		other.Up += st.Up
		other.Down += st.Down
		other.Connections += st.Connections
		if st.LastSeen > other.LastSeen {
			other.LastSeen = st.LastSeen
		}
		delete(bucket, it.name)
	}
}

func capDomainBucket(bucket map[string]*domainBucketStat, limit int) {
	if len(bucket) <= limit {
		return
	}
	type item struct {
		name  string
		total int64
		seen  int64
	}
	items := make([]item, 0, len(bucket))
	for name, st := range bucket {
		if name == usageOtherLabel {
			continue
		}
		items = append(items, item{name: name, total: st.Up + st.Down, seen: st.LastSeen})
	}
	slices.SortFunc(items, func(a, b item) int {
		if c := cmp.Compare(b.total, a.total); c != 0 {
			return c
		}
		if c := cmp.Compare(b.seen, a.seen); c != 0 {
			return c
		}
		return cmp.Compare(a.name, b.name)
	})
	keep := limit - 1
	if keep < 0 {
		keep = 0
	}
	if len(items) <= keep {
		return
	}
	other := bucket[usageOtherLabel]
	if other == nil {
		other = &domainBucketStat{}
		bucket[usageOtherLabel] = other
	}
	other.Direct = false
	for _, it := range items[keep:] {
		st := bucket[it.name]
		other.Up += st.Up
		other.Down += st.Down
		other.Connections += st.Connections
		if st.LastSeen >= other.LastSeen {
			other.LastSeen = st.LastSeen
			if st.LastNode != "" {
				other.LastNode = st.LastNode
			}
		}
		delete(bucket, it.name)
	}
}

func (s *usageStore) compactLocked(now time.Time) {
	nowHour := now.UTC().Truncate(time.Hour)
	nowDay := now.UTC().Truncate(24 * time.Hour)

	nodeHourlyCutoff := nowHour.Add(-usageNodeHourlyRetention).Unix()
	nodeDailyCutoff := nowDay.Add(-usageNodeDailyRetention).Unix()
	for ts, bucket := range s.hourly {
		if ts < nodeHourlyCutoff {
			dayTS := utcDayTS(time.Unix(ts, 0))
			if dayTS >= nodeDailyCutoff {
				dstBucket := s.daily[dayTS]
				if dstBucket == nil {
					dstBucket = make(map[string]*nodeBucketStat)
					s.daily[dayTS] = dstBucket
				}
				for name, st := range bucket {
					mergeNodeStat(dstBucket, name, st)
				}
				capNodeBucket(dstBucket, usageNodeBucketCap)
			}
			delete(s.hourly, ts)
			s.dirty = true
			continue
		}
		if len(bucket) > usageNodeBucketCap {
			capNodeBucket(bucket, usageNodeBucketCap)
			s.dirty = true
		}
	}
	for ts := range s.daily {
		if ts < nodeDailyCutoff {
			delete(s.daily, ts)
			s.dirty = true
		}
	}

	domainHourlyCutoff := nowHour.Add(-usageDomainHourlyRetention).Unix()
	domainDailyCutoff := nowDay.Add(-usageDomainDailyRetention).Unix()
	for ts, bucket := range s.domainHourly {
		if ts < domainHourlyCutoff {
			dayTS := utcDayTS(time.Unix(ts, 0))
			if dayTS >= domainDailyCutoff {
				dstBucket := s.domainDaily[dayTS]
				if dstBucket == nil {
					dstBucket = make(map[string]*domainBucketStat)
					s.domainDaily[dayTS] = dstBucket
				}
				for name, st := range bucket {
					mergeDomainStat(dstBucket, name, st)
				}
				capDomainBucket(dstBucket, usageDomainDailyCap)
			}
			delete(s.domainHourly, ts)
			s.dirty = true
			continue
		}
		if len(bucket) > usageDomainHourlyCap {
			capDomainBucket(bucket, usageDomainHourlyCap)
			s.dirty = true
		}
	}
	for ts := range s.domainDaily {
		if ts < domainDailyCutoff {
			delete(s.domainDaily, ts)
			s.dirty = true
		}
	}
}

func mergeNodeStat(dst map[string]*nodeBucketStat, name string, src *nodeBucketStat) {
	cur := dst[name]
	if cur == nil {
		cp := *src
		if name == usageOtherLabel {
			cp.Direct = false
		}
		dst[name] = &cp
		return
	}
	cur.Up += src.Up
	cur.Down += src.Down
	cur.Connections += src.Connections
	if src.LastSeen > cur.LastSeen {
		cur.LastSeen = src.LastSeen
		cur.Direct = src.Direct
	}
	if name == usageOtherLabel {
		cur.Direct = false
	}
}

func mergeDomainStat(dst map[string]*domainBucketStat, name string, src *domainBucketStat) {
	cur := dst[name]
	if cur == nil {
		cp := *src
		if name == usageOtherLabel {
			cp.Direct = false
		}
		dst[name] = &cp
		return
	}
	cur.Up += src.Up
	cur.Down += src.Down
	cur.Connections += src.Connections
	if src.LastSeen >= cur.LastSeen {
		cur.LastSeen = src.LastSeen
		if src.LastNode != "" {
			cur.LastNode = src.LastNode
		}
		cur.Direct = src.Direct
	}
	if name == usageOtherLabel {
		cur.Direct = false
	}
}

func (s *usageStore) loadLocked() {
	path := s.filePathLocked()
	if path == "" {
		return
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var data persistedUsage
	if err := json.Unmarshal(raw, &data); err != nil {
		return
	}
	if data.Hourly != nil {
		s.hourly = data.Hourly
	}
	if data.Daily != nil {
		s.daily = data.Daily
	}
	if data.DomainHourly != nil {
		s.domainHourly = data.DomainHourly
	}
	if data.DomainDaily != nil {
		s.domainDaily = data.DomainDaily
	}
}

func (s *usageStore) Flush() {
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	s.compactLocked(now)
	if s.dirty {
		s.flushLocked(now)
	}
	s.mu.Unlock()
}

func (s *usageStore) flushLocked(now time.Time) {
	path := s.filePathLocked()
	if path == "" {
		s.dirty = false
		s.lastFlush = now
		return
	}
	if err := os.MkdirAll(s.homeDir, 0o755); err != nil {
		logError("usageStore mkdir failed: %v", err)
		return
	}
	payload := persistedUsage{
		Version:      usagePersistVersion,
		Hourly:       s.hourly,
		Daily:        s.daily,
		DomainHourly: s.domainHourly,
		DomainDaily:  s.domainDaily,
	}
	encoded, err := json.Marshal(payload)
	if err != nil {
		logError("usageStore marshal failed: %v", err)
		return
	}
	tmp, err := os.CreateTemp(s.homeDir, "node_usage.*.tmp")
	if err != nil {
		logError("usageStore create temp failed: %v", err)
		return
	}
	tmpPath := tmp.Name()
	if _, err := tmp.Write(encoded); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		logError("usageStore write temp failed: %v", err)
		return
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpPath)
		logError("usageStore close temp failed: %v", err)
		return
	}
	if err := os.Rename(tmpPath, path); err != nil {
		_ = os.Remove(tmpPath)
		logError("usageStore rename failed: %v", err)
		return
	}
	s.dirty = false
	s.lastFlush = now
}

func (s *usageStore) storageBytesLocked() int64 {
	path := s.filePathLocked()
	if path == "" {
		return 0
	}
	info, err := os.Stat(path)
	if err != nil {
		return 0
	}
	return info.Size()
}

func resolveQueryWindow(rangeParam string, now time.Time, earliestDay int64, hasData bool, maxAllDays int) (rangeName, bucketKind string, fromTS, toTS, step int64) {
	nowHour := now.UTC().Truncate(time.Hour)
	nowDay := now.UTC().Truncate(24 * time.Hour)

	switch rangeParam {
	case "7d":
		return "7d", "day", nowDay.Add(-6 * 24 * time.Hour).Unix(), nowDay.Unix(), 86400
	case "30d":
		return "30d", "day", nowDay.Add(-29 * 24 * time.Hour).Unix(), nowDay.Unix(), 86400
	case "all":
		toTS = nowDay.Unix()
		minFrom := nowDay.Add(-time.Duration(maxAllDays-1) * 24 * time.Hour).Unix()
		if !hasData || earliestDay > toTS {
			fromTS = toTS
		} else if earliestDay < minFrom {
			fromTS = minFrom
		} else {
			fromTS = earliestDay
		}
		return "all", "day", fromTS, toTS, 86400
	default:
		return "24h", "hour", nowHour.Add(-23 * time.Hour).Unix(), nowHour.Unix(), 3600
	}
}

func buildZeroSeries(fromTS, toTS, step int64) ([]UsageSeriesPoint, map[int64]int) {
	count := int((toTS-fromTS)/step) + 1
	if count < 1 {
		count = 1
	}
	series := make([]UsageSeriesPoint, count)
	index := make(map[int64]int, count)
	for i := 0; i < count; i++ {
		ts := fromTS + int64(i)*step
		series[i] = UsageSeriesPoint{TS: ts}
		index[ts] = i
	}
	return series, index
}

func (s *usageStore) earliestNodeDayLocked() (int64, bool) {
	var earliest int64
	found := false
	for ts := range s.daily {
		if !found || ts < earliest {
			earliest = ts
			found = true
		}
	}
	for ts := range s.hourly {
		dayTS := utcDayTS(time.Unix(ts, 0))
		if !found || dayTS < earliest {
			earliest = dayTS
			found = true
		}
	}
	return earliest, found
}

func (s *usageStore) earliestDomainDayLocked() (int64, bool) {
	var earliest int64
	found := false
	for ts := range s.domainDaily {
		if !found || ts < earliest {
			earliest = ts
			found = true
		}
	}
	for ts := range s.domainHourly {
		dayTS := utcDayTS(time.Unix(ts, 0))
		if !found || dayTS < earliest {
			earliest = dayTS
			found = true
		}
	}
	return earliest, found
}

func (s *usageStore) QueryNodes(params NodeUsageParams) NodeUsageReport {
	s.mu.Lock()
	defer s.mu.Unlock()

	now := s.now()
	s.sampleActiveLocked(now, false)
	s.compactLocked(now)

	earliestDay, hasData := s.earliestNodeDayLocked()
	rangeName, bucketKind, fromTS, toTS, step := resolveQueryWindow(params.Range, now, earliestDay, hasData, usageNodeDailyMaxDays)
	series, seriesIndex := buildZeroSeries(fromTS, toTS, step)

	agg := make(map[string]*NodeUsageEntry)
	var totalUp, totalDown, totalConns int64

	accumulate := func(pointTS int64, bucket map[string]*nodeBucketStat) {
		idx, ok := seriesIndex[pointTS]
		if !ok {
			return
		}
		for name, st := range bucket {
			if params.Node != "" {
				if name != params.Node {
					continue
				}
			} else if !params.IncludeDirect && st.Direct {
				continue
			}

			series[idx].Up += st.Up
			series[idx].Down += st.Down
			series[idx].Connections += st.Connections
			totalUp += st.Up
			totalDown += st.Down
			totalConns += st.Connections

			entry := agg[name]
			if entry == nil {
				entry = &NodeUsageEntry{Name: name, Direct: st.Direct}
				agg[name] = entry
			}
			entry.Up += st.Up
			entry.Down += st.Down
			entry.Total = entry.Up + entry.Down
			entry.Connections += st.Connections
			if st.LastSeen > entry.LastSeen {
				entry.LastSeen = st.LastSeen
				entry.Direct = st.Direct
			}
		}
	}

	if bucketKind == "hour" {
		for ts, bucket := range s.hourly {
			if ts >= fromTS && ts <= toTS {
				accumulate(ts, bucket)
			}
		}
	} else {
		for ts, bucket := range s.daily {
			if ts >= fromTS && ts <= toTS {
				accumulate(ts, bucket)
			}
		}
		for ts, bucket := range s.hourly {
			dayTS := utcDayTS(time.Unix(ts, 0))
			if dayTS >= fromTS && dayTS <= toTS {
				accumulate(dayTS, bucket)
			}
		}
	}

	nodes := make([]NodeUsageEntry, 0, len(agg))
	for _, entry := range agg {
		nodes = append(nodes, *entry)
	}
	slices.SortFunc(nodes, func(a, b NodeUsageEntry) int {
		if c := cmp.Compare(b.Total, a.Total); c != 0 {
			return c
		}
		return cmp.Compare(a.Name, b.Name)
	})
	if params.Limit > 0 && len(nodes) > params.Limit {
		nodes = nodes[:params.Limit]
	}

	return NodeUsageReport{
		Range:            rangeName,
		Bucket:           bucketKind,
		From:             fromTS,
		To:               toTS,
		TotalUp:          totalUp,
		TotalDown:        totalDown,
		TotalConnections: totalConns,
		StorageBytes:     s.storageBytesLocked(),
		Nodes:            nodes,
		Series:           series,
	}
}

func (s *usageStore) QueryDomains(params DomainUsageParams) DomainUsageReport {
	s.mu.Lock()
	defer s.mu.Unlock()

	now := s.now()
	s.sampleActiveLocked(now, false)
	s.compactLocked(now)

	domainFilter := normalizeDomain(params.Domain)
	earliestDay, hasData := s.earliestDomainDayLocked()
	rangeName, bucketKind, fromTS, toTS, step := resolveQueryWindow(params.Range, now, earliestDay, hasData, usageDomainDailyMaxDays)
	series, seriesIndex := buildZeroSeries(fromTS, toTS, step)

	agg := make(map[string]*DomainUsageEntry)
	var totalUp, totalDown, totalConns int64

	accumulate := func(pointTS int64, bucket map[string]*domainBucketStat) {
		idx, ok := seriesIndex[pointTS]
		if !ok {
			return
		}
		for domain, st := range bucket {
			if domainFilter != "" {
				if domain != domainFilter {
					continue
				}
			} else if !params.IncludeDirect && st.Direct {
				continue
			}

			series[idx].Up += st.Up
			series[idx].Down += st.Down
			series[idx].Connections += st.Connections
			totalUp += st.Up
			totalDown += st.Down
			totalConns += st.Connections

			entry := agg[domain]
			if entry == nil {
				entry = &DomainUsageEntry{
					Domain:   domain,
					LastNode: st.LastNode,
					Direct:   st.Direct,
				}
				agg[domain] = entry
			}
			entry.Up += st.Up
			entry.Down += st.Down
			entry.Total = entry.Up + entry.Down
			entry.Connections += st.Connections
			if st.LastSeen >= entry.LastSeen {
				entry.LastSeen = st.LastSeen
				if st.LastNode != "" {
					entry.LastNode = st.LastNode
				}
				entry.Direct = st.Direct
			}
		}
	}

	if bucketKind == "hour" {
		for ts, bucket := range s.domainHourly {
			if ts >= fromTS && ts <= toTS {
				accumulate(ts, bucket)
			}
		}
	} else {
		for ts, bucket := range s.domainDaily {
			if ts >= fromTS && ts <= toTS {
				accumulate(ts, bucket)
			}
		}
		for ts, bucket := range s.domainHourly {
			dayTS := utcDayTS(time.Unix(ts, 0))
			if dayTS >= fromTS && dayTS <= toTS {
				accumulate(dayTS, bucket)
			}
		}
	}

	domains := make([]DomainUsageEntry, 0, len(agg))
	for _, entry := range agg {
		domains = append(domains, *entry)
	}
	slices.SortFunc(domains, func(a, b DomainUsageEntry) int {
		if c := cmp.Compare(b.Total, a.Total); c != 0 {
			return c
		}
		return cmp.Compare(a.Domain, b.Domain)
	})
	if params.Limit > 0 && len(domains) > params.Limit {
		domains = domains[:params.Limit]
	}

	return DomainUsageReport{
		Range:            rangeName,
		Bucket:           bucketKind,
		From:             fromTS,
		To:               toTS,
		TotalUp:          totalUp,
		TotalDown:        totalDown,
		TotalConnections: totalConns,
		StorageBytes:     s.storageBytesLocked(),
		Domains:          domains,
		Series:           series,
	}
}

func (s *usageStore) ClearNodes(node string) {
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	if node == "" {
		s.hourly = make(map[int64]map[string]*nodeBucketStat)
		s.daily = make(map[int64]map[string]*nodeBucketStat)
	} else {
		for ts, bucket := range s.hourly {
			delete(bucket, node)
			if len(bucket) == 0 {
				delete(s.hourly, ts)
			}
		}
		for ts, bucket := range s.daily {
			delete(bucket, node)
			if len(bucket) == 0 {
				delete(s.daily, ts)
			}
		}
	}
	s.dirty = true
	s.flushLocked(now)
	s.mu.Unlock()
}

func (s *usageStore) ClearDomains(domain string) {
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	target := normalizeDomain(domain)
	if target == "" {
		s.domainHourly = make(map[int64]map[string]*domainBucketStat)
		s.domainDaily = make(map[int64]map[string]*domainBucketStat)
	} else {
		for ts, bucket := range s.domainHourly {
			delete(bucket, target)
			if len(bucket) == 0 {
				delete(s.domainHourly, ts)
			}
		}
		for ts, bucket := range s.domainDaily {
			delete(bucket, target)
			if len(bucket) == 0 {
				delete(s.domainDaily, ts)
			}
		}
	}
	s.dirty = true
	s.flushLocked(now)
	s.mu.Unlock()
}
