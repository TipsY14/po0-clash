package main

import (
	"github.com/metacubex/mihomo/adapter/provider"
	P "github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"net/netip"
	"time"
)

type InitParams struct {
	HomeDir string `json:"home-dir"`
	Version int    `json:"version"`
}

type SetupParams struct {
	SelectedMap map[string]string `json:"selected-map"`
	TestURL     string            `json:"test-url"`
}

type UpdateParams struct {
	Tun                *tunSchema         `json:"tun"`
	AllowLan           *bool              `json:"allow-lan"`
	MixedPort          *int               `json:"mixed-port"`
	FindProcessMode    *P.FindProcessMode `json:"find-process-mode"`
	Mode               *tunnel.TunnelMode `json:"mode"`
	LogLevel           *log.LogLevel      `json:"log-level"`
	IPv6               *bool              `json:"ipv6"`
	TCPConcurrent      *bool              `json:"tcp-concurrent"`
	ExternalController *string            `json:"external-controller"`
	UnifiedDelay       *bool              `json:"unified-delay"`
	Authentication     *[]string          `json:"authentication"`
	GeoAutoUpdate      *bool              `json:"geo-auto-update"`
	GeoUpdateInterval  *int               `json:"geo-update-interval"`
}

type tunSchema struct {
	Enable       bool               `yaml:"enable" json:"enable"`
	Device       *string            `yaml:"device" json:"device"`
	Stack        *constant.TUNStack `yaml:"stack" json:"stack"`
	DNSHijack    *[]string          `yaml:"dns-hijack" json:"dns-hijack"`
	AutoRoute    *bool              `yaml:"auto-route" json:"auto-route"`
	RouteAddress *[]netip.Prefix    `yaml:"route-address" json:"route-address,omitempty"`
}

type SideLoadParams struct {
	ProviderName string `json:"providerName"`
	Data         string `json:"data"`
}

type ChangeProxyParams struct {
	GroupName string `json:"group-name"`
	ProxyName string `json:"proxy-name"`
}

type TestDelayParams struct {
	ProxyName string `json:"proxy-name"`
	TestUrl   string `json:"test-url"`
	Timeout   int64  `json:"timeout"`
}

type ClearNodeUsageParams struct {
	Node string `json:"node"`
}

type NodeUsageParams struct {
	Range         string `json:"range"`
	IncludeDirect bool   `json:"includeDirect"`
	IncludeLive   bool   `json:"includeLive,omitempty"`
	Node          string `json:"node"`
	Limit         int    `json:"limit"`
}

type DomainUsageParams struct {
	Range         string `json:"range"`
	IncludeDirect bool   `json:"includeDirect"`
	IncludeLive   bool   `json:"includeLive,omitempty"`
	Domain        string `json:"domain"`
	Limit         int    `json:"limit"`
}

type ClearDomainUsageParams struct {
	Domain string `json:"domain"`
}

type LiveConnectionAudit struct {
	ID          string   `json:"id"`
	Host        string   `json:"host"`
	DstPort     string   `json:"dstPort,omitempty"`
	Network     string   `json:"network,omitempty"`
	Process     string   `json:"process,omitempty"`
	Node        string   `json:"node"`
	Chains      []string `json:"chains,omitempty"`
	Rule        string   `json:"rule"`
	RulePayload string   `json:"rulePayload,omitempty"`
	Up          int64    `json:"up"`
	Down        int64    `json:"down"`
	Start       int64    `json:"start"`
}

type NodeUsageEntry struct {
	Name              string   `json:"name"`
	Up                int64    `json:"up"`
	Down              int64    `json:"down"`
	Total             int64    `json:"total"`
	Connections       int64    `json:"connections"`
	LastSeen          int64    `json:"lastSeen"`
	Direct            bool     `json:"direct"`
	ActiveConnections int      `json:"activeConnections"`
	TopDomains        []string `json:"topDomains,omitempty"`
}

type DomainUsageEntry struct {
	Domain            string `json:"domain"`
	Up                int64  `json:"up"`
	Down              int64  `json:"down"`
	Total             int64  `json:"total"`
	Connections       int64  `json:"connections"`
	LastSeen          int64  `json:"lastSeen"`
	LastNode          string `json:"lastNode"`
	LastRule          string `json:"lastRule,omitempty"`
	Direct            bool   `json:"direct"`
	ActiveConnections int    `json:"activeConnections"`
}

type UsageSeriesPoint struct {
	TS          int64 `json:"ts"`
	Up          int64 `json:"up"`
	Down        int64 `json:"down"`
	Connections int64 `json:"connections"`
}

type NodeUsageReport struct {
	Range            string                `json:"range"`
	Bucket           string                `json:"bucket"`
	From             int64                 `json:"from"`
	To               int64                 `json:"to"`
	TotalUp          int64                 `json:"totalUp"`
	TotalDown        int64                 `json:"totalDown"`
	TotalConnections int64                 `json:"totalConnections"`
	StorageBytes     int64                 `json:"storageBytes"`
	Nodes            []NodeUsageEntry      `json:"nodes"`
	Series           []UsageSeriesPoint    `json:"series"`
	LiveConnections  []LiveConnectionAudit `json:"liveConnections,omitempty"`
}

type DomainUsageReport struct {
	Range            string                `json:"range"`
	Bucket           string                `json:"bucket"`
	From             int64                 `json:"from"`
	To               int64                 `json:"to"`
	TotalUp          int64                 `json:"totalUp"`
	TotalDown        int64                 `json:"totalDown"`
	TotalConnections int64                 `json:"totalConnections"`
	StorageBytes     int64                 `json:"storageBytes"`
	Domains          []DomainUsageEntry    `json:"domains"`
	Series           []UsageSeriesPoint    `json:"series"`
	LiveConnections  []LiveConnectionAudit `json:"liveConnections,omitempty"`
}

type Traffic struct {
	Up   int64 `json:"up"`
	Down int64 `json:"down"`
}

type ExternalProvider struct {
	Name             string                     `json:"name"`
	Type             string                     `json:"type"`
	VehicleType      string                     `json:"vehicle-type"`
	Count            int                        `json:"count"`
	Path             string                     `json:"path"`
	UpdateAt         time.Time                  `json:"update-at"`
	SubscriptionInfo *provider.SubscriptionInfo `json:"subscription-info"`
}

type ProxiesData struct {
	Proxies map[string]proxySnapshot `json:"proxies"`
	All     []string                 `json:"all"`
}

const (
	messageMethod                  CoreMethod = "message"
	initClashMethod                CoreMethod = "initClash"
	getIsInitMethod                CoreMethod = "getIsInit"
	forceGcMethod                  CoreMethod = "forceGc"
	shutdownMethod                 CoreMethod = "shutdown"
	validateConfigMethod           CoreMethod = "validateConfig"
	updateConfigMethod             CoreMethod = "updateConfig"
	getProxiesMethod               CoreMethod = "getProxies"
	changeProxyMethod              CoreMethod = "changeProxy"
	getTrafficMethod               CoreMethod = "getTraffic"
	getTotalTrafficMethod          CoreMethod = "getTotalTraffic"
	resetTrafficMethod             CoreMethod = "resetTraffic"
	asyncTestDelayMethod           CoreMethod = "asyncTestDelay"
	getConnectionsMethod           CoreMethod = "getConnections"
	closeConnectionsMethod         CoreMethod = "closeConnections"
	resetConnectionsMethod         CoreMethod = "resetConnections"
	closeConnectionMethod          CoreMethod = "closeConnection"
	getExternalProvidersMethod     CoreMethod = "getExternalProviders"
	getExternalProviderMethod      CoreMethod = "getExternalProvider"
	getMemoryMethod                CoreMethod = "getMemory"
	updateGeoDataMethod            CoreMethod = "updateGeoData"
	updateExternalProviderMethod   CoreMethod = "updateExternalProvider"
	sideLoadExternalProviderMethod CoreMethod = "sideLoadExternalProvider"
	startLogMethod                 CoreMethod = "startLog"
	stopLogMethod                  CoreMethod = "stopLog"
	startListenerMethod            CoreMethod = "startListener"
	stopListenerMethod             CoreMethod = "stopListener"
	updateDnsMethod                CoreMethod = "updateDns"
	crashMethod                    CoreMethod = "crash"
	setupConfigMethod              CoreMethod = "setupConfig"
	getConfigMethod                CoreMethod = "getConfig"
	clearEffectMethod              CoreMethod = "clearEffect"
	convertShareLinksMethod        CoreMethod = "convertShareLinks"
	getNodeUsageMethod             CoreMethod = "getNodeUsage"
	clearNodeUsageMethod           CoreMethod = "clearNodeUsage"
	getDomainUsageMethod           CoreMethod = "getDomainUsage"
	clearDomainUsageMethod         CoreMethod = "clearDomainUsage"
)

type CoreMethod string

type MessageType string

type Delay struct {
	Url   string `json:"url"`
	Name  string `json:"name"`
	Value int32  `json:"value"`
}

type Message struct {
	Type MessageType `json:"type"`
	Data any         `json:"data"`
}

const (
	LogMessage       MessageType = "log"
	DelayMessage     MessageType = "delay"
	RequestMessage   MessageType = "request"
	LoadedMessage    MessageType = "loaded"
	GeoUpdateMessage MessageType = "geoUpdate"
)

type GeoUpdateStatus struct {
	Type     string `json:"type"`
	Updating bool   `json:"updating"`
	Skipped  bool   `json:"skipped,omitempty"`
	Error    string `json:"error,omitempty"`
}
