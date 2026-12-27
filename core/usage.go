package main

import (
	"cmp"
	"compress/gzip"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/constant/features"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

const (
	usageFileName              = "node_usage.json.gz"
	usageLegacyFileName        = "node_usage.json"
	usagePersistVersion        = 2
	usageSampleInterval        = 30 * time.Second
	usageBgSampleInterval      = 120 * time.Second
	usageFlushInterval         = 3 * time.Minute
	usageAndroidFlushInterval  = 10 * time.Minute
	usageBgFlushInterval       = 30 * time.Minute
	usageFlushMaxBackoff       = 30 * time.Minute
	usageTransitionFlushMinAge = 2 * time.Minute
	usageJoinGraceWindow       = 2 * time.Second
	usageMaxActiveConns        = 2048
	usageAndroidMaxActiveConns = 512
	usageMaxLiveConnections    = 100
	usageTopDomainsLimit       = 3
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
	rule          string
	direct        bool
	lastUp        int64
	lastDown      int64
	joinedAt      time.Time
	seenInManager bool
	misses        int
}

type nodeBucketStat struct {
	Up          int64 `json:"u,omitempty"`
	Down        int64 `json:"d,omitempty"`
	Connections int64 `json:"c,omitempty"`
	LastSeen    int64 `json:"l,omitempty"`
	Direct      bool  `json:"x,omitempty"`
}

type domainBucketStat struct {
	Up          int64  `json:"u,omitempty"`
	Down        int64  `json:"d,omitempty"`
	Connections int64  `json:"c,omitempty"`
	LastSeen    int64  `json:"l,omitempty"`
	LastNode    string `json:"n,omitempty"`
	LastRule    string `json:"r,omitempty"`
	Direct      bool   `json:"x,omitempty"`
}

type persistedUsage struct {
	Version      int                                    `json:"v"`
	Hourly       map[int64]map[string]*nodeBucketStat   `json:"nh,omitempty"`
	Daily        map[int64]map[string]*nodeBucketStat   `json:"nd,omitempty"`
	DomainHourly map[int64]map[string]*domainBucketStat `json:"dh,omitempty"`
	DomainDaily  map[int64]map[string]*domainBucketStat `json:"dd,omitempty"`
}

type legacyNodeBucketStat struct {
	Up          int64 `json:"up"`
	Down        int64 `json:"down"`
	Connections int64 `json:"connections"`
	LastSeen    int64 `json:"lastSeen"`
	Direct      bool  `json:"direct,omitempty"`
}

type legacyDomainBucketStat struct {
	Up          int64  `json:"up"`
	Down        int64  `json:"down"`
	Connections int64  `json:"connections"`
	LastSeen    int64  `json:"lastSeen"`
	LastNode    string `json:"lastNode,omitempty"`
	Direct      bool   `json:"direct,omitempty"`
}

type legacyPersistedUsage struct {
	Version      int                                          `json:"version"`
	Hourly       map[int64]map[string]*legacyNodeBucketStat   `json:"hourly"`
	Daily        map[int64]map[string]*legacyNodeBucketStat   `json:"daily"`
	DomainHourly map[int64]map[string]*legacyDomainBucketStat `json:"domainHourly,omitempty"`
	DomainDaily  map[int64]map[string]*legacyDomainBucketStat `json:"domainDaily,omitempty"`
}

type usageStore struct {
	mu               sync.Mutex
	homeDir          string
	active           map[string]*trackedConn
	hourly           map[int64]map[string]*nodeBucketStat
	daily            map[int64]map[string]*nodeBucketStat
	domainHourly     map[int64]map[string]*domainBucketStat
	domainDaily      map[int64]map[string]*domainBucketStat
	dirty            bool
	hasLegacyFile    bool
	lastFlush        time.Time
	wakeCh           chan struct{}
	stopCh           chan struct{}
	doneCh           chan struct{}
	running          bool
	now              func() time.Time
	isActive         func(id string) bool
	rangeActive      func(fn func(statistic.Tracker) bool)
	sampleInterval   time.Duration
	bgSampleInterval time.Duration
	flushInterval    time.Duration
	bgFlushInterval  time.Duration
	maxActiveConns   int
	lowPower         func() bool
	suspended        func() bool
	lastCompactHour  int64
	flushFailCount   int
	nextFlushAt      time.Time
}

func defaultUsageLowPower() bool {
	return !uiVisible.Load() || !screenOn.Load()
}

func defaultUsageSuspended() bool {
	return isSuspended.Load()
}

func newUsageStore() *usageStore {
	flushInterval := usageFlushInterval
	maxActive := usageMaxActiveConns
	if features.Android {
		flushInterval = usageAndroidFlushInterval
		maxActive = usageAndroidMaxActiveConns
	}
	return &usageStore{
		active:           make(map[string]*trackedConn),
		hourly:           make(map[int64]map[string]*nodeBucketStat),
		daily:            make(map[int64]map[string]*nodeBucketStat),
		domainHourly:     make(map[int64]map[string]*domainBucketStat),
		domainDaily:      make(map[int64]map[string]*domainBucketStat),
		wakeCh:           make(chan struct{}, 1),
		now:              time.Now,
		isActive:         defaultIsTrackerActive,
		rangeActive:      defaultRangeTrackers,
		sampleInterval:   usageSampleInterval,
		bgSampleInterval: usageBgSampleInterval,
		flushInterval:    flushInterval,
		bgFlushInterval:  usageBgFlushInterval,
		maxActiveConns:   maxActive,
		lowPower:         defaultUsageLowPower,
		suspended:        defaultUsageSuspended,
	}
}

func (s *usageStore) isLowPower() bool {
	return s.lowPower != nil && s.lowPower()
}

func (s *usageStore) isSuspendedState() bool {
	return s.suspended != nil && s.suspended()
}

func (s *usageStore) effectiveSampleIntervalLocked(lowPower bool) time.Duration {
	if !lowPower || s.bgSampleInterval <= 0 || s.bgSampleInterval <= s.sampleInterval {
		return s.sampleInterval
	}
	return s.bgSampleInterval
}

func (s *usageStore) effectiveFlushIntervalLocked(lowPower bool) time.Duration {
	if !lowPower || s.bgFlushInterval <= 0 || s.bgFlushInterval <= s.flushInterval {
		return s.flushInterval
	}
	return s.bgFlushInterval
}

func (s *usageStore) maybeCompactLocked(now time.Time, force bool) {
	hourTS := utcHourTS(now)
	if !force && s.lastCompactHour == hourTS {
		return
	}
	s.compactLocked(now)
	s.lastCompactHour = hourTS
}

func defaultIsTrackerActive(id string) bool {
	if statistic.DefaultManager == nil {
		return false
	}
	return statistic.DefaultManager.Get(id) != nil
}

func defaultRangeTrackers(fn func(statistic.Tracker) bool) {
	if statistic.DefaultManager == nil {
		return
	}
	statistic.DefaultManager.Range(fn)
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

func notifyUsagePowerState() {
	defaultUsageStore.signalWake()
}

func handleUsageSuspend(suspended bool) {
	s := defaultUsageStore
	if suspended {
		s.mu.Lock()
		now := s.now()
		s.sampleActiveLocked(now, false)
		s.maybeCompactLocked(now, false)
		if s.dirty && (s.nextFlushAt.IsZero() || !now.Before(s.nextFlushAt)) {
			s.flushLocked(now)
		}
		s.mu.Unlock()
	}
	s.signalWake()
}

func handleUsageScreenChanged(on bool) {
	s := defaultUsageStore
	if !on {
		s.mu.Lock()
		now := s.now()
		s.sampleActiveLocked(now, false)
		s.maybeCompactLocked(now, false)
		if s.dirty && now.Sub(s.lastFlush) >= usageTransitionFlushMinAge &&
			(s.nextFlushAt.IsZero() || !now.Before(s.nextFlushAt)) {
			s.flushLocked(now)
		}
		s.mu.Unlock()
	}
	s.signalWake()
}

func flushUsageIfDirty() {
	s := defaultUsageStore
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	s.maybeCompactLocked(now, false)
	if s.dirty && (s.nextFlushAt.IsZero() || !now.Before(s.nextFlushAt)) {
		s.flushLocked(now)
	}
	s.mu.Unlock()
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

func handleGetNodeLiveConnections(node string) []LiveConnectionAudit {
	return defaultUsageStore.QueryNodeLiveConnections(node)
}

func formatUsageRule(rule, payload string) string {
	if rule == "" {
		return ""
	}
	if payload == "" {
		return rule
	}
	return rule + "," + payload
}

func buildLiveConnectionAudit(c statistic.Tracker) (LiveConnectionAudit, bool) {
	if c == nil {
		return LiveConnectionAudit{}, false
	}
	info := c.Info()
	if info == nil {
		return LiveConnectionAudit{}, false
	}
	node := info.Chain.Last()
	if node == "" {
		node = usageUnknownNode
	}
	var dstPort, network, process string
	if info.Metadata != nil {
		if info.Metadata.DstPort > 0 {
			dstPort = strconv.Itoa(int(info.Metadata.DstPort))
		}
		network = info.Metadata.NetWork.String()
		process = info.Metadata.Process
	}
	var chains []string
	if len(info.Chain) > 0 {
		chains = slices.Clone([]string(info.Chain))
	}
	var start int64
	if !info.Start.IsZero() {
		start = info.Start.Unix()
	}
	return LiveConnectionAudit{
		ID:          c.ID(),
		Host:        extractDomain(info),
		DstPort:     dstPort,
		Network:     network,
		Process:     process,
		Node:        node,
		Chains:      chains,
		Rule:        info.Rule,
		RulePayload: info.RulePayload,
		Up:          info.UploadTotal.Load(),
		Down:        info.DownloadTotal.Load(),
		Start:       start,
	}, true
}

func sortAndCapLiveConnections(conns []LiveConnectionAudit) []LiveConnectionAudit {
	slices.SortFunc(conns, func(a, b LiveConnectionAudit) int {
		if c := cmp.Compare(b.Up+b.Down, a.Up+a.Down); c != 0 {
			return c
		}
		if c := cmp.Compare(b.Start, a.Start); c != 0 {
			return c
		}
		return cmp.Compare(a.ID, b.ID)
	})
	if len(conns) > usageMaxLiveConnections {
		conns = conns[:usageMaxLiveConnections]
	}
	return conns
}

func (s *usageStore) collectLiveConnections() []LiveConnectionAudit {
	var all []LiveConnectionAudit
	if s.rangeActive == nil {
		return all
	}
	s.rangeActive(func(c statistic.Tracker) bool {
		if item, ok := buildLiveConnectionAudit(c); ok {
			all = append(all, item)
		}
		return true
	})
	return all
}

func (s *usageStore) QueryNodeLiveConnections(node string) []LiveConnectionAudit {
	live := s.collectLiveConnections()
	filtered := make([]LiveConnectionAudit, 0, len(live))
	for _, conn := range live {
		if node == "" || conn.Node == node {
			filtered = append(filtered, conn)
		}
	}
	return sortAndCapLiveConnections(filtered)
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

func (s *usageStore) legacyFilePathLocked() string {
	if s.homeDir == "" {
		return ""
	}
	return filepath.Join(s.homeDir, usageLegacyFileName)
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
	s.hasLegacyFile = false
	s.loadLocked()
	now := s.now()
	s.maybeCompactLocked(now, true)
	s.lastFlush = now
	s.flushFailCount = 0
	s.nextFlushAt = time.Time{}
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
	var samplePeriod time.Duration
	var flushTimer *time.Timer
	var flushC <-chan time.Time
	var flushTarget time.Time

	stopSample := func() {
		if sampleTicker != nil {
			sampleTicker.Stop()
			sampleTicker = nil
			sampleC = nil
			samplePeriod = 0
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
			flushTarget = time.Time{}
		}
	}
	defer stopSample()
	defer stopFlush()

	syncTimers := func() {
		suspended := s.isSuspendedState()
		lowPower := s.isLowPower()
		s.mu.Lock()
		hasActive := len(s.active) > 0
		needFlush := s.dirty && s.homeDir != ""
		desiredSample := s.effectiveSampleIntervalLocked(lowPower)
		var target time.Time
		var now time.Time
		if needFlush && !suspended {
			now = s.now()
			target = s.lastFlush.Add(s.effectiveFlushIntervalLocked(lowPower))
			if !s.nextFlushAt.IsZero() && s.nextFlushAt.After(target) {
				target = s.nextFlushAt
			}
		}
		s.mu.Unlock()

		if !suspended && hasActive && desiredSample > 0 {
			if sampleTicker == nil || samplePeriod != desiredSample {
				stopSample()
				sampleTicker = time.NewTicker(desiredSample)
				sampleC = sampleTicker.C
				samplePeriod = desiredSample
			}
		} else {
			stopSample()
		}

		if needFlush && !suspended {
			if flushTimer == nil || !target.Equal(flushTarget) {
				stopFlush()
				flushWait := target.Sub(now)
				if flushWait < 0 {
					flushWait = 0
				}
				flushTimer = time.NewTimer(flushWait)
				flushC = flushTimer.C
				flushTarget = target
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
	s.maybeCompactLocked(now, false)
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
	rule := formatUsageRule(info.Rule, info.RulePayload)
	initUp := info.UploadTotal.Load()
	initDown := info.DownloadTotal.Load()

	s.mu.Lock()
	now := s.now()
	wasEmpty := len(s.active) == 0
	wasDirty := s.dirty
	if s.maxActiveConns > 0 && len(s.active) >= s.maxActiveConns {
		s.evictActiveLocked(now)
	}
	s.active[id] = &trackedConn{
		tracker:  c,
		node:     leaf,
		domain:   domain,
		rule:     rule,
		direct:   direct,
		lastUp:   initUp,
		lastDown: initDown,
		joinedAt: now,
	}
	hourTS := utcHourTS(now)
	nowUnix := now.Unix()
	s.addNodeDeltaLocked(hourTS, leaf, initUp, initDown, 1, nowUnix, direct)
	s.addDomainDeltaLocked(hourTS, domain, leaf, rule, initUp, initDown, 1, nowUnix, direct)
	s.dirty = true
	s.mu.Unlock()

	if wasEmpty || !wasDirty {
		s.signalWake()
	}
}

func (s *usageStore) evictActiveLocked(now time.Time) {
	s.sampleActiveLocked(now, true)
	if len(s.active) < s.maxActiveConns {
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
				s.addDomainDeltaLocked(hourTS, tc.domain, tc.node, tc.rule, deltaUp, deltaDown, 0, nowUnix, tc.direct)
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
		if tc.seenInManager || dropMissing || tc.misses >= 2 || now.Sub(tc.joinedAt) >= usageJoinGraceWindow {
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

func (s *usageStore) addDomainDeltaLocked(hourTS int64, domain, node, rule string, up, down, conns, lastSeen int64, direct bool) {
	bucket := s.domainHourly[hourTS]
	if bucket == nil {
		bucket = make(map[string]*domainBucketStat)
		s.domainHourly[hourTS] = bucket
	}
	st := bucket[domain]
	if st == nil {
		st = &domainBucketStat{LastNode: node, LastRule: rule, Direct: direct}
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
		if rule != "" {
			st.LastRule = rule
		}
		st.Direct = direct
	} else if st.LastRule == "" && rule != "" {
		st.LastRule = rule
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
			if st.LastRule != "" {
				other.LastRule = st.LastRule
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
		if src.LastRule != "" {
			cur.LastRule = src.LastRule
		}
		cur.Direct = src.Direct
	} else if cur.LastRule == "" && src.LastRule != "" {
		cur.LastRule = src.LastRule
	}
	if name == usageOtherLabel {
		cur.Direct = false
	}
}

func convertLegacyNodes(src map[int64]map[string]*legacyNodeBucketStat) map[int64]map[string]*nodeBucketStat {
	if len(src) == 0 {
		return make(map[int64]map[string]*nodeBucketStat)
	}
	dst := make(map[int64]map[string]*nodeBucketStat, len(src))
	for ts, bucket := range src {
		out := make(map[string]*nodeBucketStat, len(bucket))
		for name, st := range bucket {
			if st == nil {
				continue
			}
			out[name] = &nodeBucketStat{
				Up:          st.Up,
				Down:        st.Down,
				Connections: st.Connections,
				LastSeen:    st.LastSeen,
				Direct:      st.Direct,
			}
		}
		dst[ts] = out
	}
	return dst
}

func convertLegacyDomains(src map[int64]map[string]*legacyDomainBucketStat) map[int64]map[string]*domainBucketStat {
	if len(src) == 0 {
		return make(map[int64]map[string]*domainBucketStat)
	}
	dst := make(map[int64]map[string]*domainBucketStat, len(src))
	for ts, bucket := range src {
		out := make(map[string]*domainBucketStat, len(bucket))
		for name, st := range bucket {
			if st == nil {
				continue
			}
			out[name] = &domainBucketStat{
				Up:          st.Up,
				Down:        st.Down,
				Connections: st.Connections,
				LastSeen:    st.LastSeen,
				LastNode:    st.LastNode,
				Direct:      st.Direct,
			}
		}
		dst[ts] = out
	}
	return dst
}

func (s *usageStore) loadLocked() {
	path := s.filePathLocked()
	if path == "" {
		return
	}
	f, err := os.Open(path)
	if err == nil {
		defer func() { _ = f.Close() }()
		gz, gzErr := gzip.NewReader(f)
		if gzErr != nil {
			return
		}
		defer func() { _ = gz.Close() }()
		var data persistedUsage
		if err := json.NewDecoder(gz).Decode(&data); err != nil {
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
		return
	}
	if !errors.Is(err, os.ErrNotExist) {
		return
	}

	legacyPath := s.legacyFilePathLocked()
	raw, err := os.ReadFile(legacyPath)
	if err != nil {
		return
	}
	var legacy legacyPersistedUsage
	if err := json.Unmarshal(raw, &legacy); err != nil {
		return
	}
	s.hourly = convertLegacyNodes(legacy.Hourly)
	s.daily = convertLegacyNodes(legacy.Daily)
	s.domainHourly = convertLegacyDomains(legacy.DomainHourly)
	s.domainDaily = convertLegacyDomains(legacy.DomainDaily)
	s.hasLegacyFile = true
}

func (s *usageStore) Flush() {
	s.mu.Lock()
	now := s.now()
	s.sampleActiveLocked(now, false)
	s.maybeCompactLocked(now, false)
	if s.dirty {
		s.flushLocked(now)
	}
	s.mu.Unlock()
}

func (s *usageStore) recordFlushFailureLocked(now time.Time) {
	s.flushFailCount++
	shift := s.flushFailCount - 1
	if shift > 4 {
		shift = 4
	}
	base := s.flushInterval
	if base <= 0 {
		base = 10 * time.Millisecond
	}
	maxBackoff := usageFlushMaxBackoff
	if base > maxBackoff {
		maxBackoff = base
	}
	backoff := base << shift
	if backoff <= 0 || backoff > maxBackoff {
		backoff = maxBackoff
	}
	s.lastFlush = now
	s.nextFlushAt = now.Add(backoff)
}

func (s *usageStore) flushLocked(now time.Time) bool {
	path := s.filePathLocked()
	if path == "" {
		s.dirty = false
		s.lastFlush = now
		s.flushFailCount = 0
		s.nextFlushAt = time.Time{}
		return true
	}
	if err := os.MkdirAll(s.homeDir, 0o755); err != nil {
		logError("usageStore mkdir failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	payload := persistedUsage{
		Version:      usagePersistVersion,
		Hourly:       s.hourly,
		Daily:        s.daily,
		DomainHourly: s.domainHourly,
		DomainDaily:  s.domainDaily,
	}
	tmp, err := os.CreateTemp(s.homeDir, "node_usage.*.tmp")
	if err != nil {
		logError("usageStore create temp failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	tmpPath := tmp.Name()
	gz, err := gzip.NewWriterLevel(tmp, gzip.BestSpeed)
	if err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		logError("usageStore gzip init failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	if err := json.NewEncoder(gz).Encode(payload); err != nil {
		_ = gz.Close()
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		logError("usageStore encode failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	if err := gz.Close(); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		logError("usageStore gzip close failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpPath)
		logError("usageStore close temp failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	if err := os.Rename(tmpPath, path); err != nil {
		_ = os.Remove(tmpPath)
		logError("usageStore rename failed: %v", err)
		s.recordFlushFailureLocked(now)
		return false
	}
	if s.hasLegacyFile {
		_ = os.Remove(s.legacyFilePathLocked())
		s.hasLegacyFile = false
	}
	s.dirty = false
	s.lastFlush = now
	s.flushFailCount = 0
	s.nextFlushAt = time.Time{}
	return true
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

func (s *usageStore) computeTopDomainsLocked(
	bucketKind string,
	fromTS, toTS int64,
	targetNodes map[string]struct{},
	live []LiveConnectionAudit,
) map[string][]string {
	if len(targetNodes) == 0 {
		return nil
	}
	type domainAgg struct {
		total    int64
		lastSeen int64
		lastNode string
	}
	byDomain := make(map[string]*domainAgg)
	accumulate := func(bucket map[string]*domainBucketStat) {
		for domain, st := range bucket {
			if domain == usageOtherLabel {
				continue
			}
			cur := byDomain[domain]
			if cur == nil {
				cur = &domainAgg{lastNode: st.LastNode}
				byDomain[domain] = cur
			}
			cur.total += st.Up + st.Down
			if st.LastSeen >= cur.lastSeen {
				cur.lastSeen = st.LastSeen
				if st.LastNode != "" {
					cur.lastNode = st.LastNode
				}
			}
		}
	}
	if bucketKind == "hour" {
		for ts, bucket := range s.domainHourly {
			if ts >= fromTS && ts <= toTS {
				accumulate(bucket)
			}
		}
	} else {
		for ts, bucket := range s.domainDaily {
			if ts >= fromTS && ts <= toTS {
				accumulate(bucket)
			}
		}
		for ts, bucket := range s.domainHourly {
			dayTS := utcDayTS(time.Unix(ts, 0))
			if dayTS >= fromTS && dayTS <= toTS {
				accumulate(bucket)
			}
		}
	}

	perNode := make(map[string]map[string]int64, len(targetNodes))
	addScore := func(node, domain string, score int64) {
		if _, ok := targetNodes[node]; !ok || domain == "" || domain == usageOtherLabel {
			return
		}
		m := perNode[node]
		if m == nil {
			m = make(map[string]int64)
			perNode[node] = m
		}
		if score > m[domain] {
			m[domain] = score
		}
	}
	for domain, agg := range byDomain {
		addScore(agg.lastNode, domain, agg.total)
	}
	liveTotals := make(map[string]map[string]int64)
	for _, conn := range live {
		if _, ok := targetNodes[conn.Node]; !ok || conn.Host == "" || conn.Host == usageOtherLabel {
			continue
		}
		m := liveTotals[conn.Node]
		if m == nil {
			m = make(map[string]int64)
			liveTotals[conn.Node] = m
		}
		m[conn.Host] += conn.Up + conn.Down
	}
	for node, domains := range liveTotals {
		for domain, total := range domains {
			addScore(node, domain, total)
		}
	}

	type scored struct {
		domain string
		total  int64
	}
	result := make(map[string][]string, len(perNode))
	for node, domains := range perNode {
		items := make([]scored, 0, len(domains))
		for domain, total := range domains {
			items = append(items, scored{domain: domain, total: total})
		}
		slices.SortFunc(items, func(a, b scored) int {
			if c := cmp.Compare(b.total, a.total); c != 0 {
				return c
			}
			return cmp.Compare(a.domain, b.domain)
		})
		if len(items) > usageTopDomainsLimit {
			items = items[:usageTopDomainsLimit]
		}
		top := make([]string, len(items))
		for i, item := range items {
			top[i] = item.domain
		}
		result[node] = top
	}
	return result
}

func (s *usageStore) QueryNodes(params NodeUsageParams) NodeUsageReport {
	live := s.collectLiveConnections()
	activeByNode := make(map[string]int, len(live))
	for _, conn := range live {
		activeByNode[conn.Node]++
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	now := s.now()
	s.sampleActiveLocked(now, false)
	s.maybeCompactLocked(now, false)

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
		entry.ActiveConnections = activeByNode[entry.Name]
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

	targetNodes := make(map[string]struct{}, len(nodes))
	for _, entry := range nodes {
		targetNodes[entry.Name] = struct{}{}
	}
	topDomains := s.computeTopDomainsLocked(bucketKind, fromTS, toTS, targetNodes, live)
	for i := range nodes {
		if top := topDomains[nodes[i].Name]; len(top) > 0 {
			nodes[i].TopDomains = top
		}
	}

	var liveConns []LiveConnectionAudit
	if params.Node != "" || params.IncludeLive {
		for _, conn := range live {
			if params.Node != "" {
				if conn.Node != params.Node {
					continue
				}
			} else if !params.IncludeDirect && statistic.IsDirect(conn.Node) {
				continue
			}
			liveConns = append(liveConns, conn)
		}
		liveConns = sortAndCapLiveConnections(liveConns)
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
		LiveConnections:  liveConns,
	}
}

func (s *usageStore) QueryDomains(params DomainUsageParams) DomainUsageReport {
	live := s.collectLiveConnections()
	activeByDomain := make(map[string]int, len(live))
	for _, conn := range live {
		activeByDomain[conn.Host]++
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	now := s.now()
	s.sampleActiveLocked(now, false)
	s.maybeCompactLocked(now, false)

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
					LastRule: st.LastRule,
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
				if st.LastRule != "" {
					entry.LastRule = st.LastRule
				}
				entry.Direct = st.Direct
			} else if entry.LastRule == "" && st.LastRule != "" {
				entry.LastRule = st.LastRule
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
		entry.ActiveConnections = activeByDomain[entry.Domain]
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

	var liveConns []LiveConnectionAudit
	if domainFilter != "" || params.IncludeLive {
		for _, conn := range live {
			if domainFilter != "" {
				if conn.Host != domainFilter {
					continue
				}
			} else if !params.IncludeDirect && statistic.IsDirect(conn.Node) {
				continue
			}
			liveConns = append(liveConns, conn)
		}
		liveConns = sortAndCapLiveConnections(liveConns)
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
		LiveConnections:  liveConns,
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
	s.maybeCompactLocked(now, true)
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
	s.maybeCompactLocked(now, true)
	s.flushLocked(now)
	s.mu.Unlock()
}
