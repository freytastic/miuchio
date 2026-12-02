package main

import (
	"encoding/json"
	"net/http"
)

// Temporary and served only with IP_CHECK=true: echoes the caller's own
// address headers so TRUSTED_PROXY_HEADER matches what the host really sends,
// then this file and its route get deleted
func ipCheck(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	_ = json.NewEncoder(w).Encode(map[string]string{
		"remote_addr":              r.RemoteAddr,
		"x_real_ip":                r.Header.Get("X-Real-IP"),
		"x_forwarded_for":          r.Header.Get("X-Forwarded-For"),
		"x_envoy_external_address": r.Header.Get("X-Envoy-External-Address"),
		"forwarded":                r.Header.Get("Forwarded"),
	})
}
