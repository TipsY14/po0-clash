package main

import (
	"net/url"
	"strconv"
	"strings"

	"github.com/metacubex/chi"
	"github.com/metacubex/chi/render"
	"github.com/metacubex/http"
	"github.com/metacubex/mihomo/hub/route"
)

func init() {
	route.Register(registerUsageRoutes)
}

func registerUsageRoutes(r chi.Router) {
	r.Route("/traffic/nodes", func(r chi.Router) {
		r.Get("/", getTrafficNodes)
		r.Delete("/", deleteTrafficNodes)
		r.Get("/{name}", getTrafficNode)
		r.Delete("/{name}", deleteTrafficNode)
		r.Get("/{name}/connections", getTrafficNodeConnections)
	})
	r.Route("/traffic/domains", func(r chi.Router) {
		r.Get("/", getTrafficDomains)
		r.Delete("/", deleteTrafficDomains)
		r.Get("/{domain}", getTrafficDomain)
		r.Delete("/{domain}", deleteTrafficDomain)
	})
}

func usagePathParam(r *http.Request, key string) string {
	param := chi.URLParam(r, key)
	if unescaped, err := url.PathUnescape(param); err == nil {
		return unescaped
	}
	return param
}

func parseUsageBoolQuery(v string) bool {
	return v == "1" || strings.EqualFold(v, "true")
}

func parseUsageLimitQuery(v string) int {
	limit, err := strconv.Atoi(v)
	if err != nil || limit < 0 {
		return 0
	}
	return limit
}

func getTrafficNodes(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	report := handleGetNodeUsage(&NodeUsageParams{
		Range:         q.Get("range"),
		IncludeDirect: parseUsageBoolQuery(q.Get("includeDirect")),
		IncludeLive:   parseUsageBoolQuery(q.Get("includeLive")),
		Node:          q.Get("node"),
		Limit:         parseUsageLimitQuery(q.Get("limit")),
	})
	render.JSON(w, r, report)
}

func getTrafficNode(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	report := handleGetNodeUsage(&NodeUsageParams{
		Range:       q.Get("range"),
		IncludeLive: parseUsageBoolQuery(q.Get("includeLive")),
		Node:        usagePathParam(r, "name"),
	})
	render.JSON(w, r, report)
}

func getTrafficNodeConnections(w http.ResponseWriter, r *http.Request) {
	name := usagePathParam(r, "name")
	conns := handleGetNodeLiveConnections(name)
	if conns == nil {
		conns = []LiveConnectionAudit{}
	}
	render.JSON(w, r, render.M{
		"node":        name,
		"count":       len(conns),
		"connections": conns,
	})
}

func deleteTrafficNodes(w http.ResponseWriter, r *http.Request) {
	handleClearNodeUsage(&ClearNodeUsageParams{})
	render.NoContent(w, r)
}

func deleteTrafficNode(w http.ResponseWriter, r *http.Request) {
	handleClearNodeUsage(&ClearNodeUsageParams{
		Node: usagePathParam(r, "name"),
	})
	render.NoContent(w, r)
}

func getTrafficDomains(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	report := handleGetDomainUsage(&DomainUsageParams{
		Range:         q.Get("range"),
		IncludeDirect: parseUsageBoolQuery(q.Get("includeDirect")),
		IncludeLive:   parseUsageBoolQuery(q.Get("includeLive")),
		Domain:        q.Get("domain"),
		Limit:         parseUsageLimitQuery(q.Get("limit")),
	})
	render.JSON(w, r, report)
}

func getTrafficDomain(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	report := handleGetDomainUsage(&DomainUsageParams{
		Range:       q.Get("range"),
		IncludeLive: parseUsageBoolQuery(q.Get("includeLive")),
		Domain:      usagePathParam(r, "domain"),
	})
	render.JSON(w, r, report)
}

func deleteTrafficDomains(w http.ResponseWriter, r *http.Request) {
	handleClearDomainUsage(&ClearDomainUsageParams{})
	render.NoContent(w, r)
}

func deleteTrafficDomain(w http.ResponseWriter, r *http.Request) {
	handleClearDomainUsage(&ClearDomainUsageParams{
		Domain: usagePathParam(r, "domain"),
	})
	render.NoContent(w, r)
}
