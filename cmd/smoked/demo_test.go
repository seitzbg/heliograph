package main

import (
	"testing"
	"time"
)

// The demo set is what a first-time user sees from `docker run`. A probe that needs a tool the
// image does not ship (irtt) leaves a permanently empty panel there.
func TestDemoMonitorsAvoidUnbundledProbes(t *testing.T) {
	for _, m := range demoMonitors(10, time.Minute) {
		if m.ProbeKind == "IRTT" {
			t.Errorf("demo target %q uses IRTT, which the container image cannot run", m.Name)
		}
	}
}
