package lab

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// HostIP is the host's address on the lab bridge.
const HostIP = "10.5.0.1"

func (c *Cluster) monitorSocket(node string) string {
	return filepath.Join(c.StateLink, c.Name, node+".monitor")
}

// qemu returns the ID and command line of the node's QEMU process.
func (c *Cluster) qemu(node string) (string, []string, error) {
	entries, _ := os.ReadDir("/proc")
	for _, entry := range entries {
		cmdline, err := os.ReadFile(filepath.Join("/proc", entry.Name(), "cmdline"))
		if err != nil {
			continue
		}
		argv := strings.Split(string(cmdline), "\x00")
		if strings.Contains(argv[0], "qemu-system") && strings.Contains(string(cmdline), c.monitorSocket(node)) {
			return entry.Name(), argv, nil
		}
	}
	return "", nil, fmt.Errorf("no QEMU process for %s", node)
}

// Freeze stops (SIGSTOP) or, with resume, continues the node's QEMU process.
// A stopped VM falls silent at once, as a power loss or a hang would, and can
// still run again. Killing QEMU would also end talosctl's launcher, which does
// not start the VM again.
func (c *Cluster) Freeze(ctx context.Context, node string, resume bool) error {
	pid, _, err := c.qemu(node)
	if err != nil {
		return err
	}
	signal := "-STOP"
	if resume {
		signal = "-CONT"
	}
	_, err = c.sudo(ctx, "kill", signal, pid)
	return err
}
