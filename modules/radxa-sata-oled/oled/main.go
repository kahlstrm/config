package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func parseI2CAddr(raw string) (uint8, error) {
	v, err := strconv.ParseUint(strings.TrimSpace(raw), 0, 8)
	if err != nil {
		return 0, fmt.Errorf("invalid I2C address %q: %w", raw, err)
	}
	if v < 0x03 || v > 0x77 {
		return 0, fmt.Errorf("I2C address 0x%02x out of 7-bit range (0x03..0x77)", v)
	}
	return uint8(v), nil
}

func main() {
	device := flag.String("device", "/dev/i2c-1", "Linux I2C bus device")
	addrFlag := flag.String("addr", "0x3c", "7-bit I2C address of SSD1306")
	height := flag.Int("height", 32, "OLED pixel height (32 or 64)")
	interval := flag.Duration("interval", 5*time.Second, "Page cycle interval")
	unitsFlag := flag.String("units", "home-assistant,unifi", "Comma-separated systemd unit names")
	flag.Parse()

	addr, err := parseI2CAddr(*addrFlag)
	if err != nil {
		log.Fatalf("radxa-sata-oled: %v", err)
	}
	if *interval < time.Second {
		log.Fatalf("radxa-sata-oled: interval must be >= 1s, got %s", *interval)
	}

	canvas, err := NewCanvas(*height)
	if err != nil {
		log.Fatalf("radxa-sata-oled: %v", err)
	}
	display, err := OpenI2CDisplay(*device, addr, *height)
	if err != nil {
		log.Fatalf("radxa-sata-oled: %v", err)
	}
	defer func() {
		if offErr := display.Off(); offErr != nil {
			log.Printf("radxa-sata-oled: display off failed: %v", offErr)
		}
		if closeErr := display.Close(); closeErr != nil {
			log.Printf("radxa-sata-oled: close failed: %v", closeErr)
		}
	}()

	var units []string
	for _, u := range strings.Split(*unitsFlag, ",") {
		if trimmed := strings.TrimSpace(u); trimmed != "" {
			units = append(units, trimmed)
		}
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	pageIdx := 0
	renderNext := func() error {
		snap := CollectSnapshot(ctx, units)
		pages := FormatPages(snap, *height)
		page := pages[pageIdx%len(pages)]
		pageIdx++
		canvas.Clear()
		for row, line := range page {
			canvas.DrawText(row, line)
		}
		return display.Render(canvas)
	}

	if err := renderNext(); err != nil {
		log.Fatalf("radxa-sata-oled: initial render failed: %v", err)
	}

	ticker := time.NewTicker(*interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if err := renderNext(); err != nil {
				log.Printf("radxa-sata-oled: render failed: %v", err)
			}
		}
	}
}
