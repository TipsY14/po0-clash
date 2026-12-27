package main

import (
	"compress/gzip"
	"encoding/json"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/gofrs/uuid/v5"
	"github.com/metacubex/chi"
	"github.com/metacubex/http"
	"github.com/metacubex/http/httptest"
	"github.com/metacubex/mihomo/common/atomic"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
)

type usageTestTracker struct {
	id   string
	info *statistic.TrackerInfo
}

func (t *usageTestTracker) ID() string                     { return t.id }
func (t *usageTestTracker) Close() error                   { return nil }
func (t *usageTestTracker) Info() *statistic.TrackerInfo   { return t.info }
func (t *usageTestTracker) Chains() constant.Chain         { return t.info.Chain }
func (t *usageTestTracker) ProviderChains() constant.Chain { return t.info.ProviderChain }
func (t *usageTestTracker) AppendToChains(adapter constant.ProxyAdapter) {
	t.info.Chain = append(t.info.Chain, adapter.Name())
}
func (t *usageTestTracker) RemoteDestination() string { return "example.test:443" }

func newUsageTestTracker(node, host string, up, down int64) *usageTestTracker {
	id := uuid.Must(uuid.NewV4())
	return &usageTestTracker{
		id: id.String(),
		info: &statistic.TrackerInfo{
			UUID:          id,
			Metadata:      &constant.Metadata{Host: host, DstPort: 443},
			UploadTotal:   atomic.NewInt64(up),
			DownloadTotal: atomic.NewInt64(down),
			Start:         time.Unix(1735100400, 0).UTC(),
			Chain:         constant.Chain{node, "Proxy"},
		},
	}
}

func newTestUsageStore(t *testing.T, start time.Time) (*usageStore, *time.Time, map[string]bool) {
	t.Helper()
	now := start.UTC()
	active := make(map[string]bool)
	store := newUsageStore()
	store.now = func() time.Time { return now }
	store.isActive = func(id string) bool { return active[id] }
	store.Init(t.TempDir())
	tunnel.UpdateProxies(map[string]constant.Proxy{"DIRECT": namedProxy("DIRECT")}, nil)
	t.Cleanup(func() {
		store.Shutdown()
		tunnel.UpdateProxies(nil, nil)
	})
	return store, &now, active
}

func TestUsageShortLivedConnectionCaptureAfterLeave(t *testing.T) {
	base := time.Date(2025, 1, 10, 12, 30, 0, 0, time.UTC)
	store, _, active := newTestUsageStore(t, base)

	tr := newUsageTestTracker("HK-01", "GitHub.com.", 0, 0)
	active[tr.ID()] = true
	store.RecordJoin(tr)

	tr.info.UploadTotal.Add(1500)
	tr.info.DownloadTotal.Add(8500)
	delete(active, tr.ID())

	nodeReport := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if nodeReport.TotalUp != 1500 || nodeReport.TotalDown != 8500 || nodeReport.TotalConnections != 1 {
		t.Fatalf("unexpected node totals: %+v", nodeReport)
	}
	if len(nodeReport.Nodes) != 1 || nodeReport.Nodes[0].Name != "HK-01" || nodeReport.Nodes[0].Total != 10000 {
		t.Fatalf("unexpected node entries: %+v", nodeReport.Nodes)
	}

	domainReport := store.QueryDomains(DomainUsageParams{Range: "24h"})
	if domainReport.TotalUp != 1500 || domainReport.TotalDown != 8500 || domainReport.TotalConnections != 1 {
		t.Fatalf("unexpected domain totals: %+v", domainReport)
	}
	if len(domainReport.Domains) != 1 {
		t.Fatalf("expected 1 domain entry, got %d", len(domainReport.Domains))
	}
	d := domainReport.Domains[0]
	if d.Domain != "github.com" || d.LastNode != "HK-01" || d.Total != 10000 || d.Connections != 1 {
		t.Fatalf("unexpected domain entry: %+v", d)
	}
}

func TestUsageLongLivedConnectionSplitsDeltasAcrossHours(t *testing.T) {
	base := time.Date(2025, 1, 10, 10, 15, 0, 0, time.UTC)
	store, now, active := newTestUsageStore(t, base)

	tr := newUsageTestTracker("JP-01", "api.example.com", 0, 0)
	active[tr.ID()] = true
	store.RecordJoin(tr)

	tr.info.UploadTotal.Add(100)
	tr.info.DownloadTotal.Add(400)
	store.sampleTick()

	*now = base.Add(1 * time.Hour)
	tr.info.UploadTotal.Add(250)
	tr.info.DownloadTotal.Add(750)
	store.sampleTick()

	*now = base.Add(2 * time.Hour)
	tr.info.UploadTotal.Add(50)
	tr.info.DownloadTotal.Add(150)
	delete(active, tr.ID())

	nodeReport := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if nodeReport.TotalUp != 400 || nodeReport.TotalDown != 1300 || nodeReport.TotalConnections != 1 {
		t.Fatalf("unexpected node totals: %+v", nodeReport)
	}
	if len(nodeReport.Series) != 24 {
		t.Fatalf("expected 24 hourly series points, got %d", len(nodeReport.Series))
	}

	hour0 := utcHourTS(base)
	hour1 := utcHourTS(base.Add(1 * time.Hour))
	hour2 := utcHourTS(base.Add(2 * time.Hour))
	seriesByTS := make(map[int64]UsageSeriesPoint, len(nodeReport.Series))
	for _, pt := range nodeReport.Series {
		seriesByTS[pt.TS] = pt
	}
	if seriesByTS[hour0].Up != 100 || seriesByTS[hour0].Down != 400 || seriesByTS[hour0].Connections != 1 {
		t.Fatalf("hour0 mismatch: %+v", seriesByTS[hour0])
	}
	if seriesByTS[hour1].Up != 250 || seriesByTS[hour1].Down != 750 || seriesByTS[hour1].Connections != 0 {
		t.Fatalf("hour1 mismatch: %+v", seriesByTS[hour1])
	}
	if seriesByTS[hour2].Up != 50 || seriesByTS[hour2].Down != 150 || seriesByTS[hour2].Connections != 0 {
		t.Fatalf("hour2 mismatch: %+v", seriesByTS[hour2])
	}

	domainReport := store.QueryDomains(DomainUsageParams{Range: "24h"})
	if domainReport.TotalUp != 400 || domainReport.TotalDown != 1300 {
		t.Fatalf("unexpected domain totals: %+v", domainReport)
	}
}

func TestUsageCompactionAndRetentionPruning(t *testing.T) {
	base := time.Date(2025, 4, 15, 12, 0, 0, 0, time.UTC)
	store, _, _ := newTestUsageStore(t, base)

	oldNodeHour := base.Add(-8 * 24 * time.Hour)
	expiredNodeDay := base.Add(-95 * 24 * time.Hour)
	oldDomainHour := base.Add(-8 * 24 * time.Hour)
	expiredDomainDay := base.Add(-35 * 24 * time.Hour)
	recentHour := base.Add(-2 * time.Hour)

	store.mu.Lock()
	store.hourly[utcHourTS(oldNodeHour)] = map[string]*nodeBucketStat{
		"SG-01": {Up: 100, Down: 200, Connections: 2, LastSeen: oldNodeHour.Unix()},
	}
	store.hourly[utcHourTS(recentHour)] = map[string]*nodeBucketStat{
		"SG-01": {Up: 10, Down: 20, Connections: 1, LastSeen: recentHour.Unix()},
	}
	store.daily[utcDayTS(expiredNodeDay)] = map[string]*nodeBucketStat{
		"OLD-NODE": {Up: 999, Down: 999, Connections: 5, LastSeen: expiredNodeDay.Unix()},
	}
	store.domainHourly[utcHourTS(oldDomainHour)] = map[string]*domainBucketStat{
		"old.example.com": {Up: 300, Down: 400, Connections: 3, LastSeen: oldDomainHour.Unix(), LastNode: "SG-01"},
	}
	store.domainDaily[utcDayTS(expiredDomainDay)] = map[string]*domainBucketStat{
		"expired.example.com": {Up: 500, Down: 500, Connections: 4, LastSeen: expiredDomainDay.Unix(), LastNode: "SG-01"},
	}
	store.compactLocked(base)
	store.mu.Unlock()

	if _, exists := store.hourly[utcHourTS(oldNodeHour)]; exists {
		t.Fatal("hourly node bucket older than 7d should have been compacted")
	}
	if _, exists := store.daily[utcDayTS(expiredNodeDay)]; exists {
		t.Fatal("daily node bucket older than 90d should have been pruned")
	}
	if _, exists := store.domainHourly[utcHourTS(oldDomainHour)]; exists {
		t.Fatal("hourly domain bucket older than 7d should have been compacted")
	}
	if _, exists := store.domainDaily[utcDayTS(expiredDomainDay)]; exists {
		t.Fatal("daily domain bucket older than 30d should have been pruned")
	}

	nodeReport := store.QueryNodes(NodeUsageParams{Range: "all"})
	if nodeReport.TotalUp != 110 || nodeReport.TotalDown != 220 {
		t.Fatalf("unexpected compacted node totals: %+v", nodeReport)
	}
	domainReport := store.QueryDomains(DomainUsageParams{Range: "all"})
	if domainReport.TotalUp != 300 || domainReport.TotalDown != 400 {
		t.Fatalf("unexpected compacted domain totals: %+v", domainReport)
	}
	if len(domainReport.Domains) != 1 || domainReport.Domains[0].Domain != "old.example.com" {
		t.Fatalf("unexpected compacted domains: %+v", domainReport.Domains)
	}
}

func TestUsageBucketCapsMergeIntoOther(t *testing.T) {
	base := time.Date(2025, 2, 1, 8, 0, 0, 0, time.UTC)
	store, _, _ := newTestUsageStore(t, base)
	hourTS := utcHourTS(base)

	store.mu.Lock()
	for i := 1; i <= 140; i++ {
		name := fmt.Sprintf("node-%03d", i)
		store.addNodeDeltaLocked(hourTS, name, int64(i), int64(i*2), 1, base.Unix(), i%2 == 0)
	}
	for i := 1; i <= 80; i++ {
		domain := fmt.Sprintf("d%03d.example.com", i)
		store.addDomainDeltaLocked(hourTS, domain, "HK-01", "DOMAIN-SUFFIX,example.com", int64(i), int64(i*2), 1, base.Unix(), i%2 == 0)
	}
	dayTS := utcDayTS(base.Add(-10 * 24 * time.Hour))
	dailyDomains := make(map[string]*domainBucketStat, 220)
	for i := 1; i <= 220; i++ {
		domain := fmt.Sprintf("day-%03d.example.com", i)
		dailyDomains[domain] = &domainBucketStat{
			Up:          int64(i),
			Down:        int64(i * 2),
			Connections: 1,
			LastSeen:    dayTS,
			LastNode:    "HK-01",
			Direct:      true,
		}
	}
	capDomainBucket(dailyDomains, usageDomainDailyCap)
	store.mu.Unlock()

	nodeBucket := store.hourly[hourTS]
	if len(nodeBucket) != usageNodeBucketCap {
		t.Fatalf("node bucket len = %d, want %d", len(nodeBucket), usageNodeBucketCap)
	}
	otherNode := nodeBucket[usageOtherLabel]
	if otherNode == nil || otherNode.Direct {
		t.Fatalf("expected non-direct Other node bucket, got %+v", otherNode)
	}

	domainBucket := store.domainHourly[hourTS]
	if len(domainBucket) != usageDomainHourlyCap {
		t.Fatalf("domain hourly bucket len = %d, want %d", len(domainBucket), usageDomainHourlyCap)
	}
	otherDomain := domainBucket[usageOtherLabel]
	if otherDomain == nil || otherDomain.Direct {
		t.Fatalf("expected non-direct Other domain bucket, got %+v", otherDomain)
	}

	if len(dailyDomains) != usageDomainDailyCap {
		t.Fatalf("domain daily bucket len = %d, want %d", len(dailyDomains), usageDomainDailyCap)
	}
	if dailyDomains[usageOtherLabel] == nil || dailyDomains[usageOtherLabel].Direct {
		t.Fatalf("expected non-direct Other daily domain bucket, got %+v", dailyDomains[usageOtherLabel])
	}
}

func TestUsagePersistenceReloadAndCorruptFallback(t *testing.T) {
	base := time.Date(2025, 3, 5, 14, 0, 0, 0, time.UTC)
	dir := t.TempDir()

	store1 := newUsageStore()
	store1.now = func() time.Time { return base }
	store1.isActive = func(string) bool { return false }
	store1.Init(dir)

	tr := newUsageTestTracker("US-01", "openai.com", 500, 2500)
	store1.RecordJoin(tr)
	store1.Shutdown()

	path := filepath.Join(dir, usageFileName)
	if info, err := os.Stat(path); err != nil || info.Size() == 0 {
		t.Fatalf("expected non-empty persisted file, err=%v", err)
	}

	store2 := newUsageStore()
	store2.now = func() time.Time { return base.Add(10 * time.Minute) }
	store2.isActive = func(string) bool { return false }
	store2.Init(dir)
	defer store2.Shutdown()

	nodeReport := store2.QueryNodes(NodeUsageParams{Range: "24h"})
	if nodeReport.TotalUp != 500 || nodeReport.TotalDown != 2500 || nodeReport.StorageBytes <= 0 {
		t.Fatalf("unexpected reloaded node report: %+v", nodeReport)
	}
	domainReport := store2.QueryDomains(DomainUsageParams{Range: "24h"})
	if domainReport.TotalUp != 500 || domainReport.TotalDown != 2500 || len(domainReport.Domains) != 1 || domainReport.Domains[0].Domain != "openai.com" {
		t.Fatalf("unexpected reloaded domain report: %+v", domainReport)
	}

	corruptDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(corruptDir, usageFileName), []byte("{corrupt json"), 0o644); err != nil {
		t.Fatal(err)
	}
	store3 := newUsageStore()
	store3.now = func() time.Time { return base }
	store3.isActive = func(string) bool { return false }
	store3.Init(corruptDir)
	defer store3.Shutdown()
	empty := store3.QueryNodes(NodeUsageParams{Range: "24h"})
	if len(empty.Nodes) != 0 || empty.TotalUp != 0 {
		t.Fatalf("expected empty report after corrupt file, got %+v", empty)
	}
}

func TestUsageFiltersSortingAndClear(t *testing.T) {
	base := time.Date(2025, 3, 6, 9, 0, 0, 0, time.UTC)
	store, _, active := newTestUsageStore(t, base)

	trProxyA := newUsageTestTracker("HK-01", "alpha.com", 100, 900)
	trProxyB := newUsageTestTracker("JP-01", "beta.com", 500, 500)
	trDirect := newUsageTestTracker("DIRECT", "direct.local", 1000, 4000)

	for _, tr := range []*usageTestTracker{trProxyA, trProxyB, trDirect} {
		active[tr.ID()] = true
		store.RecordJoin(tr)
	}

	// Default excludes DIRECT; tie-break on equal total (1000) sorts ascending by name.
	rep := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if rep.TotalUp != 600 || rep.TotalDown != 1400 || len(rep.Nodes) != 2 {
		t.Fatalf("expected only proxy nodes, got %+v", rep)
	}
	if rep.Nodes[0].Name != "HK-01" || rep.Nodes[1].Name != "JP-01" {
		t.Fatalf("unexpected tie-break order: %+v", rep.Nodes)
	}

	// Limit caps returned nodes slice while keeping full totals.
	limited := store.QueryNodes(NodeUsageParams{Range: "24h", Limit: 1})
	if len(limited.Nodes) != 1 || limited.TotalUp != 600 || limited.TotalDown != 1400 {
		t.Fatalf("limit should not alter totals: %+v", limited)
	}

	// IncludeDirect includes DIRECT.
	withDirect := store.QueryNodes(NodeUsageParams{Range: "24h", IncludeDirect: true})
	if len(withDirect.Nodes) != 3 || withDirect.Nodes[0].Name != "DIRECT" || !withDirect.Nodes[0].Direct {
		t.Fatalf("expected DIRECT first when includeDirect=true, got %+v", withDirect.Nodes)
	}

	// Querying a direct node or domain by exact name bypasses includeDirect=false.
	directNode := store.QueryNodes(NodeUsageParams{Range: "24h", Node: "DIRECT"})
	if len(directNode.Nodes) != 1 || directNode.TotalUp != 1000 || directNode.TotalDown != 4000 {
		t.Fatalf("direct node query failed: %+v", directNode)
	}
	directDomain := store.QueryDomains(DomainUsageParams{Range: "24h", Domain: "DIRECT.LOCAL."})
	if len(directDomain.Domains) != 1 || directDomain.TotalUp != 1000 || directDomain.TotalDown != 4000 {
		t.Fatalf("direct domain query failed: %+v", directDomain)
	}

	// Clear single node preserves other nodes and does not replay prior bytes of active conn.
	store.ClearNodes("HK-01")
	trProxyA.info.UploadTotal.Add(50)
	afterClearSingle := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if afterClearSingle.TotalUp != 550 || afterClearSingle.TotalDown != 500 {
		t.Fatalf("unexpected totals after single node clear: %+v", afterClearSingle)
	}

	// Clear all nodes empties node report while domain report remains intact.
	store.ClearNodes("")
	afterClearAllNodes := store.QueryNodes(NodeUsageParams{Range: "24h", IncludeDirect: true})
	if len(afterClearAllNodes.Nodes) != 0 || afterClearAllNodes.TotalUp != 0 {
		t.Fatalf("expected empty nodes after clear all, got %+v", afterClearAllNodes)
	}
	domainsStillPresent := store.QueryDomains(DomainUsageParams{Range: "24h"})
	if len(domainsStillPresent.Domains) != 2 {
		t.Fatalf("clearing nodes should not wipe domains: %+v", domainsStillPresent.Domains)
	}

	// Clear single domain then clear all domains.
	store.ClearDomains("alpha.com")
	afterClearSingleDomain := store.QueryDomains(DomainUsageParams{Range: "24h"})
	if len(afterClearSingleDomain.Domains) != 1 || afterClearSingleDomain.Domains[0].Domain != "beta.com" {
		t.Fatalf("unexpected domains after single clear: %+v", afterClearSingleDomain.Domains)
	}
	store.ClearDomains("")
	afterClearAllDomains := store.QueryDomains(DomainUsageParams{Range: "24h", IncludeDirect: true})
	if len(afterClearAllDomains.Domains) != 0 {
		t.Fatalf("expected empty domains after clear all, got %+v", afterClearAllDomains.Domains)
	}
}

func TestUsageDomainExtractionFallbacks(t *testing.T) {
	if got := extractDomain(&statistic.TrackerInfo{Metadata: &constant.Metadata{Host: "  Example.COM. ", SniffHost: "sniff.test"}}); got != "example.com" {
		t.Fatalf("host extraction = %q", got)
	}
	if got := extractDomain(&statistic.TrackerInfo{Metadata: &constant.Metadata{SniffHost: "Sniff.Example.org."}}); got != "sniff.example.org" {
		t.Fatalf("sniff fallback = %q", got)
	}
	if got := extractDomain(&statistic.TrackerInfo{Metadata: &constant.Metadata{DstIP: netip.MustParseAddr("1.1.1.1")}}); got != "1.1.1.1" {
		t.Fatalf("ip fallback = %q", got)
	}
	if got := extractDomain(&statistic.TrackerInfo{Metadata: &constant.Metadata{}}); got != usageUnknownDomain {
		t.Fatalf("unknown fallback = %q", got)
	}
}

func TestUsageHTTPRoutesAndRPC(t *testing.T) {
	base := time.Date(2025, 3, 10, 16, 0, 0, 0, time.UTC)
	prevStore := defaultUsageStore
	store, _, _ := newTestUsageStore(t, base)
	defaultUsageStore = store
	t.Cleanup(func() { defaultUsageStore = prevStore })

	store.RecordJoin(newUsageTestTracker("HK 01", "github.com", 200, 800))
	store.RecordJoin(newUsageTestTracker("JP-01", "google.com", 100, 300))
	store.RecordJoin(newUsageTestTracker("DIRECT", "lan.local", 50, 50))

	liveHK := newUsageTestTracker("HK 01", "api.github.com", 120, 480)
	liveHK.info.Metadata.NetWork = constant.TCP
	liveHK.info.Metadata.Process = "curl"
	liveHK.info.Rule = "DOMAIN-SUFFIX"
	liveHK.info.RulePayload = "github.com"
	store.rangeActive = func(fn func(statistic.Tracker) bool) {
		fn(liveHK)
	}

	r := chi.NewRouter()
	registerUsageRoutes(r)

	// GET /traffic/nodes
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/traffic/nodes?range=24h&limit=1&includeLive=true", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /traffic/nodes status = %d", rec.Code)
	}
	var nodesRep NodeUsageReport
	if err := json.Unmarshal(rec.Body.Bytes(), &nodesRep); err != nil {
		t.Fatalf("decode nodes report: %v", err)
	}
	if len(nodesRep.Nodes) != 1 || nodesRep.Nodes[0].Name != "HK 01" || nodesRep.TotalUp != 300 || nodesRep.TotalDown != 1100 {
		t.Fatalf("unexpected GET /traffic/nodes body: %+v", nodesRep)
	}
	if len(nodesRep.LiveConnections) != 1 || nodesRep.LiveConnections[0].Process != "curl" {
		t.Fatalf("expected live connections when includeLive=true, got %+v", nodesRep.LiveConnections)
	}

	// GET /traffic/nodes/{name}/connections
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/traffic/nodes/HK%2001/connections", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /traffic/nodes/{name}/connections status = %d", rec.Code)
	}
	var nodeConnsResp struct {
		Node        string                `json:"node"`
		Count       int                   `json:"count"`
		Connections []LiveConnectionAudit `json:"connections"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &nodeConnsResp); err != nil {
		t.Fatalf("decode node connections: %v", err)
	}
	if nodeConnsResp.Node != "HK 01" || nodeConnsResp.Count != 1 || len(nodeConnsResp.Connections) != 1 {
		t.Fatalf("unexpected node connections payload: %+v", nodeConnsResp)
	}
	c := nodeConnsResp.Connections[0]
	if c.Host != "api.github.com" || c.DstPort != "443" || c.Network != "tcp" || c.Process != "curl" || c.Rule != "DOMAIN-SUFFIX" || c.RulePayload != "github.com" {
		t.Fatalf("unexpected live connection audit fields: %+v", c)
	}

	// Empty node connections returns empty array, not null.
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/traffic/nodes/JP-01/connections", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"connections":[]`) {
		t.Fatalf("expected empty connections array, status=%d body=%s", rec.Code, rec.Body.String())
	}

	// GET /traffic/nodes/{name} with URL-escaped space
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/traffic/nodes/HK%2001?range=7d", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /traffic/nodes/{name} status = %d", rec.Code)
	}
	var singleNodeRep NodeUsageReport
	if err := json.Unmarshal(rec.Body.Bytes(), &singleNodeRep); err != nil {
		t.Fatalf("decode single node report: %v", err)
	}
	if singleNodeRep.Range != "7d" || singleNodeRep.Bucket != "day" || len(singleNodeRep.Nodes) != 1 || singleNodeRep.Nodes[0].Name != "HK 01" {
		t.Fatalf("unexpected single node report: %+v", singleNodeRep)
	}

	// GET /traffic/domains
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/traffic/domains?range=24h&includeDirect=1", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /traffic/domains status = %d", rec.Code)
	}
	var domainsRep DomainUsageReport
	if err := json.Unmarshal(rec.Body.Bytes(), &domainsRep); err != nil {
		t.Fatalf("decode domains report: %v", err)
	}
	if len(domainsRep.Domains) != 3 || domainsRep.Domains[0].Domain != "github.com" {
		t.Fatalf("unexpected GET /traffic/domains body: %+v", domainsRep)
	}

	// GET /traffic/domains/{domain}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodGet, "/traffic/domains/github.com?range=30d", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /traffic/domains/{domain} status = %d", rec.Code)
	}
	var singleDomainRep DomainUsageReport
	if err := json.Unmarshal(rec.Body.Bytes(), &singleDomainRep); err != nil {
		t.Fatalf("decode single domain report: %v", err)
	}
	if singleDomainRep.Range != "30d" || len(singleDomainRep.Domains) != 1 || singleDomainRep.Domains[0].Domain != "github.com" {
		t.Fatalf("unexpected single domain report: %+v", singleDomainRep)
	}

	// DELETE /traffic/nodes/{name}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodDelete, "/traffic/nodes/HK%2001", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /traffic/nodes/{name} status = %d", rec.Code)
	}
	if rep := store.QueryNodes(NodeUsageParams{Range: "24h"}); len(rep.Nodes) != 1 || rep.Nodes[0].Name != "JP-01" {
		t.Fatalf("expected only JP-01 after deleting HK 01, got %+v", rep.Nodes)
	}

	// DELETE /traffic/nodes
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodDelete, "/traffic/nodes", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /traffic/nodes status = %d", rec.Code)
	}
	if rep := store.QueryNodes(NodeUsageParams{Range: "24h", IncludeDirect: true}); len(rep.Nodes) != 0 {
		t.Fatalf("expected no nodes after DELETE /traffic/nodes, got %+v", rep.Nodes)
	}

	// DELETE /traffic/domains/{domain}
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodDelete, "/traffic/domains/github.com", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /traffic/domains/{domain} status = %d", rec.Code)
	}
	if rep := store.QueryDomains(DomainUsageParams{Range: "24h"}); len(rep.Domains) != 1 || rep.Domains[0].Domain != "google.com" {
		t.Fatalf("expected only google.com after deleting github.com, got %+v", rep.Domains)
	}

	// DELETE /traffic/domains
	rec = httptest.NewRecorder()
	req = httptest.NewRequest(http.MethodDelete, "/traffic/domains", nil)
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("DELETE /traffic/domains status = %d", rec.Code)
	}
	if rep := store.QueryDomains(DomainUsageParams{Range: "24h", IncludeDirect: true}); len(rep.Domains) != 0 {
		t.Fatalf("expected no domains after DELETE /traffic/domains, got %+v", rep.Domains)
	}
}

func TestUsageLiveConnectionsRuleAuditAndTopDomains(t *testing.T) {
	base := time.Date(2025, 3, 12, 10, 0, 0, 0, time.UTC)
	store, _, active := newTestUsageStore(t, base)

	var liveList []statistic.Tracker
	store.rangeActive = func(fn func(statistic.Tracker) bool) {
		for _, tr := range liveList {
			if !fn(tr) {
				return
			}
		}
	}

	makeTracker := func(node, host, rule, payload, proc string, up, down int64) *usageTestTracker {
		tr := newUsageTestTracker(node, host, up, down)
		tr.info.Metadata.NetWork = constant.TCP
		tr.info.Metadata.Process = proc
		tr.info.Rule = rule
		tr.info.RulePayload = payload
		active[tr.ID()] = true
		store.RecordJoin(tr)
		return tr
	}

	t1 := makeTracker("HK-01", "d1.com", "DOMAIN-SUFFIX", "d1.com", "chrome", 100, 900)
	t2 := makeTracker("HK-01", "d2.com", "GEOIP", "US", "firefox", 500, 1500)
	t3 := makeTracker("HK-01", "d3.com", "MATCH", "", "ssh", 50, 150)
	makeTracker("HK-01", "d4.com", "DOMAIN", "d4.com", "curl", 10, 20)
	tDirect := makeTracker("DIRECT", "lan.local", "IP-CIDR", "192.168.0.0/16", "ping", 9000, 9000)
	liveList = []statistic.Tracker{t1, t2, t3, tDirect}

	// Default node report omits liveConnections, populates activeConnections & topDomains (max 3).
	rep := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if len(rep.LiveConnections) != 0 {
		t.Fatalf("expected no liveConnections by default, got %d", len(rep.LiveConnections))
	}
	if len(rep.Nodes) != 1 || rep.Nodes[0].ActiveConnections != 3 {
		t.Fatalf("unexpected activeConnections: %+v", rep.Nodes)
	}
	wantTop := []string{"d2.com", "d1.com", "d3.com"}
	if len(rep.Nodes[0].TopDomains) != 3 ||
		rep.Nodes[0].TopDomains[0] != wantTop[0] ||
		rep.Nodes[0].TopDomains[1] != wantTop[1] ||
		rep.Nodes[0].TopDomains[2] != wantTop[2] {
		t.Fatalf("topDomains = %v, want %v", rep.Nodes[0].TopDomains, wantTop)
	}

	// Querying a specific node populates liveConnections sorted desc by up+down.
	nodeRep := store.QueryNodes(NodeUsageParams{Range: "24h", Node: "HK-01"})
	if len(nodeRep.LiveConnections) != 3 {
		t.Fatalf("expected 3 live connections for HK-01, got %d", len(nodeRep.LiveConnections))
	}
	if nodeRep.LiveConnections[0].Host != "d2.com" || nodeRep.LiveConnections[1].Host != "d1.com" || nodeRep.LiveConnections[2].Host != "d3.com" {
		t.Fatalf("unexpected live connection sort order: %+v", nodeRep.LiveConnections)
	}

	// Domain report tracks lastRule and activeConnections, and populates liveConnections on domain filter.
	domRep := store.QueryDomains(DomainUsageParams{Range: "24h", Domain: "d2.com"})
	if len(domRep.Domains) != 1 || domRep.Domains[0].LastRule != "GEOIP,US" || domRep.Domains[0].ActiveConnections != 1 {
		t.Fatalf("unexpected domain entry: %+v", domRep.Domains)
	}
	if len(domRep.LiveConnections) != 1 || domRep.LiveConnections[0].Rule != "GEOIP" || domRep.LiveConnections[0].RulePayload != "US" {
		t.Fatalf("unexpected domain liveConnections: %+v", domRep.LiveConnections)
	}

	// MATCH with empty payload formats without trailing comma.
	matchRep := store.QueryDomains(DomainUsageParams{Range: "24h", Domain: "d3.com"})
	if len(matchRep.Domains) != 1 || matchRep.Domains[0].LastRule != "MATCH" {
		t.Fatalf("expected LastRule=MATCH, got %+v", matchRep.Domains)
	}

	// Cap liveConnections at 100.
	liveList = make([]statistic.Tracker, 0, 120)
	for i := 0; i < 120; i++ {
		tr := newUsageTestTracker("HK-01", fmt.Sprintf("cap-%03d.test", i), int64(i), int64(i*2))
		liveList = append(liveList, tr)
	}
	capped := store.QueryNodes(NodeUsageParams{Range: "24h", Node: "HK-01"})
	if len(capped.LiveConnections) != usageMaxLiveConnections {
		t.Fatalf("liveConnections len = %d, want %d", len(capped.LiveConnections), usageMaxLiveConnections)
	}
	if capped.LiveConnections[0].Host != "cap-119.test" {
		t.Fatalf("expected highest traffic connection first, got %+v", capped.LiveConnections[0])
	}
}

func TestUsageGzipPersistenceAndLegacyMigration(t *testing.T) {
	base := time.Date(2025, 3, 15, 12, 0, 0, 0, time.UTC)
	dir := t.TempDir()

	// Seed legacy uncompressed node_usage.json.
	hourTS := utcHourTS(base)
	legacyPayload := fmt.Sprintf(
		`{"version":1,"hourly":{"%d":{"HK-01":{"up":100,"down":400,"connections":2,"lastSeen":%d}}},"daily":{},"domainHourly":{"%d":{"github.com":{"up":100,"down":400,"connections":2,"lastSeen":%d,"lastNode":"HK-01"}}}}`,
		hourTS, base.Unix(), hourTS, base.Unix(),
	)
	legacyPath := filepath.Join(dir, usageLegacyFileName)
	if err := os.WriteFile(legacyPath, []byte(legacyPayload), 0o644); err != nil {
		t.Fatal(err)
	}

	store := newUsageStore()
	store.now = func() time.Time { return base }
	store.isActive = func(string) bool { return false }
	store.Init(dir)

	rep := store.QueryNodes(NodeUsageParams{Range: "24h"})
	if rep.TotalUp != 100 || rep.TotalDown != 400 {
		t.Fatalf("failed to load legacy file: %+v", rep)
	}

	// Trigger a write and shutdown to persist gzip file and remove legacy file.
	tr := newUsageTestTracker("HK-01", "openai.com", 50, 150)
	tr.info.Rule = "DOMAIN-SUFFIX"
	tr.info.RulePayload = "openai.com"
	store.RecordJoin(tr)
	store.Shutdown()

	gzPath := filepath.Join(dir, usageFileName)
	info, err := os.Stat(gzPath)
	if err != nil || info.Size() == 0 {
		t.Fatalf("expected non-empty gzip file, err=%v", err)
	}
	if _, err := os.Stat(legacyPath); !os.IsNotExist(err) {
		t.Fatalf("expected legacy file to be removed after gzip save, err=%v", err)
	}

	// Verify file is valid gzip containing compact JSON keys.
	f, err := os.Open(gzPath)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = f.Close() }()
	gz, err := gzip.NewReader(f)
	if err != nil {
		t.Fatalf("expected valid gzip stream: %v", err)
	}
	defer func() { _ = gz.Close() }()
	var rawMap map[string]any
	if err := json.NewDecoder(gz).Decode(&rawMap); err != nil {
		t.Fatalf("decode compact json: %v", err)
	}
	if _, ok := rawMap["nh"]; !ok {
		t.Fatalf("expected compact key 'nh' in persisted gzip JSON: %+v", rawMap)
	}

	// Reload from .json.gz and verify lastRule and storageBytes.
	store2 := newUsageStore()
	store2.now = func() time.Time { return base.Add(5 * time.Minute) }
	store2.isActive = func(string) bool { return false }
	store2.Init(dir)
	defer store2.Shutdown()

	reloadedNodes := store2.QueryNodes(NodeUsageParams{Range: "24h"})
	if reloadedNodes.TotalUp != 150 || reloadedNodes.TotalDown != 550 || reloadedNodes.StorageBytes != info.Size() {
		t.Fatalf("unexpected reloaded nodes report: %+v (want storageBytes=%d)", reloadedNodes, info.Size())
	}
	reloadedDomains := store2.QueryDomains(DomainUsageParams{Range: "24h", Domain: "openai.com"})
	if len(reloadedDomains.Domains) != 1 || reloadedDomains.Domains[0].LastRule != "DOMAIN-SUFFIX,openai.com" {
		t.Fatalf("expected lastRule to survive gzip reload, got %+v", reloadedDomains.Domains)
	}
}

func TestUsageFlushFailureBacksOffWithoutSpinning(t *testing.T) {
	base := time.Date(2025, 4, 1, 10, 0, 0, 0, time.UTC)
	now := base
	blocker := filepath.Join(t.TempDir(), "not-a-dir")
	if err := os.WriteFile(blocker, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}

	store := newUsageStore()
	store.now = func() time.Time { return now }
	store.isActive = func(string) bool { return false }
	store.flushInterval = 15 * time.Millisecond
	store.Init(blocker)
	t.Cleanup(store.Shutdown)

	tr := newUsageTestTracker("HK-01", "fail.test", 10, 20)
	store.RecordJoin(tr)
	store.Flush()

	store.mu.Lock()
	firstFails := store.flushFailCount
	firstNext := store.nextFlushAt
	firstLast := store.lastFlush
	store.mu.Unlock()

	if firstFails != 1 {
		t.Fatalf("flushFailCount = %d, want 1", firstFails)
	}
	if !firstLast.Equal(now) {
		t.Fatalf("lastFlush = %v, want %v", firstLast, now)
	}
	if want := now.Add(15 * time.Millisecond); !firstNext.Equal(want) {
		t.Fatalf("nextFlushAt = %v, want %v", firstNext, want)
	}

	now = now.Add(15 * time.Millisecond)
	store.Flush()

	store.mu.Lock()
	secondFails := store.flushFailCount
	secondNext := store.nextFlushAt
	store.mu.Unlock()

	if secondFails != 2 {
		t.Fatalf("flushFailCount = %d, want 2", secondFails)
	}
	if want := now.Add(30 * time.Millisecond); !secondNext.Equal(want) {
		t.Fatalf("nextFlushAt = %v, want %v", secondNext, want)
	}

	// Wait briefly to prove the background loop does not spin on failed flushes.
	time.Sleep(50 * time.Millisecond)
	store.mu.Lock()
	afterSleepFails := store.flushFailCount
	store.mu.Unlock()
	if afterSleepFails > 3 {
		t.Fatalf("background loop spun on flush failure: flushFailCount=%d", afterSleepFails)
	}
}

func TestUsageSuspendFlushesOnceAndPausesSampling(t *testing.T) {
	base := time.Date(2025, 4, 2, 10, 0, 0, 0, time.UTC)
	now := base
	dir := t.TempDir()

	prevStore := defaultUsageStore
	prevSuspended := isSuspended.Load()
	store := newUsageStore()
	store.now = func() time.Time { return now }
	store.isActive = func(string) bool { return true }
	store.sampleInterval = 15 * time.Millisecond
	store.bgSampleInterval = 15 * time.Millisecond
	store.flushInterval = time.Hour
	store.bgFlushInterval = time.Hour
	defaultUsageStore = store
	isSuspended.Store(false)
	store.Init(dir)
	t.Cleanup(func() {
		store.Shutdown()
		defaultUsageStore = prevStore
		isSuspended.Store(prevSuspended)
	})

	tr := newUsageTestTracker("SG-01", "suspend.test", 100, 200)
	store.RecordJoin(tr)

	isSuspended.Store(true)
	handleUsageSuspend(true)

	gzPath := filepath.Join(dir, usageFileName)
	if _, err := os.Stat(gzPath); err != nil {
		t.Fatalf("expected dirty usage flushed on suspend, stat err=%v", err)
	}

	tr.info.DownloadTotal.Add(500)
	time.Sleep(60 * time.Millisecond)

	store.mu.Lock()
	lastDownWhileSuspended := store.active[tr.ID()].lastDown
	dirtyWhileSuspended := store.dirty
	store.mu.Unlock()
	if lastDownWhileSuspended != 200 || dirtyWhileSuspended {
		t.Fatalf("expected sampling paused while suspended: lastDown=%d dirty=%v", lastDownWhileSuspended, dirtyWhileSuspended)
	}

	isSuspended.Store(false)
	handleUsageSuspend(false)
	time.Sleep(60 * time.Millisecond)

	store.mu.Lock()
	lastDownAfterResume := store.active[tr.ID()].lastDown
	store.mu.Unlock()
	if lastDownAfterResume != 700 {
		t.Fatalf("expected sampling resumed after unsuspend: lastDown=%d, want 700", lastDownAfterResume)
	}
}

func TestUsageScreenOffAndLowPowerAdaptsIntervalAndEvictsClosed(t *testing.T) {
	base := time.Date(2025, 4, 3, 10, 0, 0, 0, time.UTC)
	now := base
	dir := t.TempDir()

	prevStore := defaultUsageStore
	prevScreen := screenOn.Load()
	prevUI := uiVisible.Load()
	store := newUsageStore()
	store.now = func() time.Time { return now }
	store.isActive = func(string) bool { return false }
	store.sampleInterval = 30 * time.Second
	store.bgSampleInterval = 120 * time.Second
	defaultUsageStore = store
	screenOn.Store(true)
	uiVisible.Store(true)
	store.Init(dir)
	t.Cleanup(func() {
		store.Shutdown()
		defaultUsageStore = prevStore
		screenOn.Store(prevScreen)
		uiVisible.Store(prevUI)
	})

	if got := store.effectiveSampleIntervalLocked(false); got != 30*time.Second {
		t.Fatalf("foreground sample interval = %v, want 30s", got)
	}
	if got := store.effectiveSampleIntervalLocked(true); got != 120*time.Second {
		t.Fatalf("background sample interval = %v, want 120s", got)
	}

	tr := newUsageTestTracker("JP-01", "short.test", 10, 20)
	store.RecordJoin(tr)

	// Closed tracker older than usageJoinGraceWindow is evicted on the first sweep.
	now = base.Add(usageJoinGraceWindow + time.Second)
	store.sampleTick()
	store.mu.Lock()
	_, stillActive := store.active[tr.ID()]
	store.mu.Unlock()
	if stillActive {
		t.Fatal("expected closed tracker past join grace window to be evicted on first sweep")
	}

	tr2 := newUsageTestTracker("JP-01", "screen.test", 40, 80)
	store.RecordJoin(tr2)
	now = now.Add(usageTransitionFlushMinAge)
	screenOn.Store(false)
	handleUsageScreenChanged(false)

	gzPath := filepath.Join(dir, usageFileName)
	if _, err := os.Stat(gzPath); err != nil {
		t.Fatalf("expected dirty usage flushed on screen off after min age, stat err=%v", err)
	}
	store.mu.Lock()
	dirtyAfterScreenOff := store.dirty
	store.mu.Unlock()
	if dirtyAfterScreenOff {
		t.Fatal("expected dirty=false after screen-off flush")
	}
}
