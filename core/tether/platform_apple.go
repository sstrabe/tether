//go:build ios || darwin

package tether

import (
	"fmt"
	"os"

	"github.com/tailscale/wireguard-go/tun"
	"golang.org/x/sys/unix"
	"tailscale.com/net/netmon"
)

// tunFromFD wraps the utun descriptor the packet tunnel provider owns, the
// way WireGuard's iOS app does (wireguard-apple api-apple.go wgTurnOn): a dup,
// so closing our device never closes iOS's descriptor; non-blocking, for Go's
// poller; and MTU 0, since wireguard-go would otherwise set the MTU with a
// SIOCSIFMTU ioctl that the extension's sandbox refuses. The provider sets the
// MTU through NEPacketTunnelNetworkSettings instead.
func tunFromFD(fd int) (tun.Device, error) {
	dup, err := unix.Dup(fd)
	if err != nil {
		return nil, fmt.Errorf("dup: %w", err)
	}
	if err := unix.SetNonblock(dup, true); err != nil {
		unix.Close(dup)
		return nil, fmt.Errorf("non-blocking: %w", err)
	}
	dev, err := tun.CreateTUNFromFile(os.NewFile(uintptr(dup), "/dev/tun"), 0)
	if err != nil {
		unix.Close(dup)
		return nil, err
	}
	return dev, nil
}

// setDefaultInterface tells netmon which interface NWPathMonitor sees as
// the way out; sockets are bound to it (IP_BOUND_IF) so they don't loop
// back into the tunnel.
func setDefaultInterface(name string) {
	netmon.UpdateLastKnownDefaultRouteInterface(name)
}
