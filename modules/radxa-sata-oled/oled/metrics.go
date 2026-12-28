package main

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type UnitStatus struct {
	Name  string
	State string
}

type Snapshot struct {
	Host       string
	IPv4       string
	TempC      float64
	HasTemp    bool
	Load1      float64
	HasLoad    bool
	MemUsedMiB uint64
	MemTotMiB  uint64
	DiskUsedPc int
	HasDisk    bool
	Uptime     time.Duration
	Units      []UnitStatus
}

func parseMemInfo(r io.Reader) (usedMiB, totalMiB uint64, err error) {
	var totalKiB, availKiB uint64
	var gotTotal, gotAvail bool
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		fields := strings.Fields(sc.Text())
		if len(fields) < 2 {
			continue
		}
		switch fields[0] {
		case "MemTotal:":
			v, parseErr := strconv.ParseUint(fields[1], 10, 64)
			if parseErr != nil {
				return 0, 0, fmt.Errorf("parse MemTotal: %w", parseErr)
			}
			totalKiB, gotTotal = v, true
		case "MemAvailable:":
			v, parseErr := strconv.ParseUint(fields[1], 10, 64)
			if parseErr != nil {
				return 0, 0, fmt.Errorf("parse MemAvailable: %w", parseErr)
			}
			availKiB, gotAvail = v, true
		}
	}
	if err := sc.Err(); err != nil {
		return 0, 0, err
	}
	if !gotTotal || !gotAvail {
		return 0, 0, fmt.Errorf("meminfo missing MemTotal or MemAvailable")
	}
	if availKiB > totalKiB {
		availKiB = totalKiB
	}
	return (totalKiB - availKiB) / 1024, totalKiB / 1024, nil
}

func parseLoadAvg(s string) (float64, error) {
	fields := strings.Fields(s)
	if len(fields) == 0 {
		return 0, fmt.Errorf("empty loadavg")
	}
	return strconv.ParseFloat(fields[0], 64)
}

func parseMilliTemp(s string) (float64, error) {
	v, err := strconv.ParseFloat(strings.TrimSpace(s), 64)
	if err != nil {
		return 0, err
	}
	return v / 1000.0, nil
}

func parseUptime(s string) (time.Duration, error) {
	fields := strings.Fields(s)
	if len(fields) == 0 {
		return 0, fmt.Errorf("empty uptime")
	}
	secs, err := strconv.ParseFloat(fields[0], 64)
	if err != nil {
		return 0, err
	}
	return time.Duration(secs * float64(time.Second)), nil
}

func firstNonLoopbackIPv4() string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return "no-net"
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			ipNet, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipNet.IP.To4()
			if ip4 == nil || ip4.IsLinkLocalUnicast() {
				continue
			}
			return ip4.String()
		}
	}
	return "no-ip"
}

func unitActiveState(ctx context.Context, unit string) string {
	cmdCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	out, err := exec.CommandContext(cmdCtx, "systemctl", "is-active", unit).Output()
	state := strings.TrimSpace(string(out))
	if state != "" {
		return state
	}
	if err != nil {
		return "err"
	}
	return "unknown"
}

func CollectSnapshot(ctx context.Context, units []string) Snapshot {
	snap := Snapshot{
		Host: "ha",
		IPv4: firstNonLoopbackIPv4(),
	}
	if h, err := os.Hostname(); err == nil && h != "" {
		snap.Host = h
	}
	if b, err := os.ReadFile("/sys/class/thermal/thermal_zone0/temp"); err == nil {
		if t, err := parseMilliTemp(string(b)); err == nil {
			snap.TempC, snap.HasTemp = t, true
		}
	}
	if b, err := os.ReadFile("/proc/loadavg"); err == nil {
		if l, err := parseLoadAvg(string(b)); err == nil {
			snap.Load1, snap.HasLoad = l, true
		}
	}
	if f, err := os.Open("/proc/meminfo"); err == nil {
		if used, tot, err := parseMemInfo(f); err == nil {
			snap.MemUsedMiB, snap.MemTotMiB = used, tot
		}
		_ = f.Close()
	}
	var st syscall.Statfs_t
	if err := syscall.Statfs("/", &st); err == nil && st.Blocks > 0 {
		used := st.Blocks - st.Bavail
		snap.DiskUsedPc = int((used * 100) / st.Blocks)
		snap.HasDisk = true
	}
	if b, err := os.ReadFile("/proc/uptime"); err == nil {
		if u, err := parseUptime(string(b)); err == nil {
			snap.Uptime = u
		}
	}
	for _, u := range units {
		u = strings.TrimSpace(u)
		if u == "" {
			continue
		}
		snap.Units = append(snap.Units, UnitStatus{
			Name:  u,
			State: unitActiveState(ctx, u),
		})
	}
	return snap
}

func formatUptime(d time.Duration) string {
	totalMin := int(d.Minutes())
	days := totalMin / (60 * 24)
	hours := (totalMin / 60) % 24
	mins := totalMin % 60
	if days > 0 {
		return fmt.Sprintf("%dd%02dh", days, hours)
	}
	return fmt.Sprintf("%dh%02dm", hours, mins)
}

func fitLine(s string) string {
	if len(s) <= maxCols {
		return s
	}
	return s[:maxCols]
}

func shortUnitName(name string) string {
	switch name {
	case "home-assistant":
		return "HA"
	case "unifi":
		return "UNIFI"
	default:
		if len(name) > 8 {
			return strings.ToUpper(name[:8])
		}
		return strings.ToUpper(name)
	}
}

// FormatPages builds screen pages of at most 21-char lines tailored to the OLED row count.
func FormatPages(s Snapshot, height int) [][]string {
	tempStr := "T:--"
	if s.HasTemp {
		tempStr = fmt.Sprintf("T:%.0fC", s.TempC)
	}
	loadStr := "L:--"
	if s.HasLoad {
		loadStr = fmt.Sprintf("L:%.2f", s.Load1)
	}
	memStr := "MEM:--"
	if s.MemTotMiB > 0 {
		memStr = fmt.Sprintf("RAM:%d/%dM", s.MemUsedMiB, s.MemTotMiB)
	}
	diskStr := "SSD:--"
	if s.HasDisk {
		diskStr = fmt.Sprintf("SSD:%d%%", s.DiskUsedPc)
	}
	header := fitLine(fmt.Sprintf("%s %s", s.Host, s.IPv4))
	cpuLine := fitLine(fmt.Sprintf("%s %s", tempStr, loadStr))
	ramLine := fitLine(memStr)
	diskUpLine := fitLine(fmt.Sprintf("%s UP:%s", diskStr, formatUptime(s.Uptime)))

	if height >= 64 {
		lines := []string{header, cpuLine, ramLine, diskUpLine}
		for _, u := range s.Units {
			if len(lines) >= 8 {
				break
			}
			lines = append(lines, fitLine(fmt.Sprintf("%-6s %s", shortUnitName(u.Name)+":", u.State)))
		}
		return [][]string{lines}
	}

	// 128x32: 4 rows per page, cycling system stats and service health.
	page1 := []string{header, cpuLine, ramLine, diskUpLine}
	if len(s.Units) == 0 {
		return [][]string{page1}
	}
	page2 := []string{header}
	for _, u := range s.Units {
		if len(page2) >= 4 {
			break
		}
		page2 = append(page2, fitLine(fmt.Sprintf("%-6s %s", shortUnitName(u.Name)+":", u.State)))
	}
	return [][]string{page1, page2}
}
