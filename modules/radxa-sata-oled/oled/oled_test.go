package main

import (
	"bytes"
	"strings"
	"testing"
	"time"
)

func TestInitCommands(t *testing.T) {
	for _, tc := range []struct {
		height  int
		mux     byte
		comPins byte
	}{
		{height: 32, mux: 0x1F, comPins: 0x02},
		{height: 64, mux: 0x3F, comPins: 0x12},
	} {
		cmds, err := InitCommands(tc.height)
		if err != nil {
			t.Fatalf("InitCommands(%d) unexpected error: %v", tc.height, err)
		}
		if cmds[0] != 0xAE || cmds[len(cmds)-1] != 0xAF {
			t.Fatalf("InitCommands(%d) must start with display-off (0xAE) and end with display-on (0xAF)", tc.height)
		}
		if !bytes.Contains(cmds, []byte{0xA8, tc.mux}) {
			t.Fatalf("InitCommands(%d) missing multiplex 0x%02x", tc.height, tc.mux)
		}
		if !bytes.Contains(cmds, []byte{0xDA, tc.comPins}) {
			t.Fatalf("InitCommands(%d) missing COM pins 0x%02x", tc.height, tc.comPins)
		}
	}
	if _, err := InitCommands(48); err == nil {
		t.Fatal("expected error for unsupported height 48")
	}
}

func TestCanvasDrawTextAndClipping(t *testing.T) {
	c, err := NewCanvas(32)
	if err != nil {
		t.Fatalf("NewCanvas(32): %v", err)
	}
	if len(c.Buf) != 128*4 {
		t.Fatalf("buffer size = %d, want 512", len(c.Buf))
	}
	c.DrawText(0, "HA 10.1.1.20")
	// Verify first glyph ('H') landed at column 0..4 on page 0.
	wantH := font5x7['H']
	for col := 0; col < 5; col++ {
		if c.Buf[col] != wantH[col] {
			t.Fatalf("page 0 col %d = 0x%02x, want 0x%02x", col, c.Buf[col], wantH[col])
		}
	}
	// Long text must truncate cleanly without panicking or spilling into row 1.
	c.Clear()
	c.DrawText(0, strings.Repeat("X", 40))
	for i := 128; i < len(c.Buf); i++ {
		if c.Buf[i] != 0 {
			t.Fatalf("row 0 text spilled into byte %d", i)
		}
	}
	// Out-of-range row is a no-op.
	c.DrawText(4, "ignored")
}

func TestMetricParsers(t *testing.T) {
	memSample := "MemTotal:       16384000 kB\nMemFree:         2000000 kB\nMemAvailable:   12288000 kB\n"
	used, tot, err := parseMemInfo(strings.NewReader(memSample))
	if err != nil {
		t.Fatalf("parseMemInfo: %v", err)
	}
	if tot != 16000 || used != 4000 {
		t.Fatalf("parseMemInfo = (%d, %d), want (4000, 16000)", used, tot)
	}
	if _, _, err := parseMemInfo(strings.NewReader("MemTotal: 100 kB\n")); err == nil {
		t.Fatal("expected error when MemAvailable is missing")
	}

	load, err := parseLoadAvg("0.42 0.31 0.25 1/245 1234\n")
	if err != nil || load != 0.42 {
		t.Fatalf("parseLoadAvg = (%v, %v), want (0.42, nil)", load, err)
	}
	if _, err := parseLoadAvg("  "); err == nil {
		t.Fatal("expected error for blank loadavg")
	}

	temp, err := parseMilliTemp("47250\n")
	if err != nil || temp != 47.25 {
		t.Fatalf("parseMilliTemp = (%v, %v), want (47.25, nil)", temp, err)
	}

	up, err := parseUptime("93784.5 12345.0\n")
	if err != nil || formatUptime(up) != "1d02h" {
		t.Fatalf("parseUptime/formatUptime = (%v, %q, %v)", up, formatUptime(up), err)
	}
}

func TestFormatPagesBounds(t *testing.T) {
	snap := Snapshot{
		Host:       "ha",
		IPv4:       "10.1.1.20",
		TempC:      48.6,
		HasTemp:    true,
		Load1:      0.35,
		HasLoad:    true,
		MemUsedMiB: 2150,
		MemTotMiB:  16000,
		DiskUsedPc: 18,
		HasDisk:    true,
		Uptime:     3*24*time.Hour + 4*time.Hour,
		Units: []UnitStatus{
			{Name: "home-assistant", State: "active"},
			{Name: "unifi", State: "active"},
		},
	}

	pages32 := FormatPages(snap, 32)
	if len(pages32) != 2 {
		t.Fatalf("128x32 page count = %d, want 2", len(pages32))
	}
	for pIdx, page := range pages32 {
		if len(page) > 4 {
			t.Fatalf("128x32 page %d has %d rows, max 4", pIdx, len(page))
		}
		for rIdx, line := range page {
			if len(line) > maxCols {
				t.Fatalf("page %d row %d exceeds %d cols: %q", pIdx, rIdx, maxCols, line)
			}
		}
	}

	pages64 := FormatPages(snap, 64)
	if len(pages64) != 1 || len(pages64[0]) != 6 {
		t.Fatalf("128x64 pages = %#v, want 1 page with 6 rows", pages64)
	}
}

func TestParseI2CAddr(t *testing.T) {
	addr, err := parseI2CAddr("0x3c")
	if err != nil || addr != 0x3c {
		t.Fatalf("parseI2CAddr(0x3c) = (0x%02x, %v)", addr, err)
	}
	for _, bad := range []string{"0x00", "0x78", "not-an-addr"} {
		if _, err := parseI2CAddr(bad); err == nil {
			t.Fatalf("expected error for %q", bad)
		}
	}
}
