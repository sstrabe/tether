package tether

import "testing"

func TestAppHealthDropsUpdateNotice(t *testing.T) {
	got := appHealth([]string{
		"An update from version 1.106.0 to 1.106.6 is available. Run `tailscale update` or `tailscale set --auto-update` to update now.",
		"not connected to home DERP region 1",
	})
	if len(got) != 1 || got[0] != "not connected to home DERP region 1" {
		t.Fatalf("appHealth = %q", got)
	}
}
