package edid

import (
	"bytes"
	"encoding/binary"
	"strings"
	"testing"
)

func blockChecksumOK(block []byte) bool {
	var sum byte
	for _, b := range block {
		sum += b
	}
	return sum == 0
}

func TestBuildValidModes(t *testing.T) {
	cases := []struct {
		name string
		spec Spec
	}{
		{name: "1080p60-sdr", spec: Spec{Width: 1920, Height: 1080, FPS: 60, HDR: false}},
		{name: "4k60-sdr", spec: Spec{Width: 3840, Height: 2160, FPS: 60, HDR: false}},
		{name: "4k144-hdr", spec: Spec{Width: 3840, Height: 2160, FPS: 144, HDR: true}},
		{name: "4k240-sdr", spec: Spec{Width: 3840, Height: 2160, FPS: 240, HDR: false}},
		{name: "4k240-hdr", spec: Spec{Width: 3840, Height: 2160, FPS: 240, HDR: true}},
		{name: "macbook-16-10-hdr", spec: Spec{Width: 3024, Height: 1964, FPS: 120, HDR: true}},
		{name: "ultrawide-gt-4095", spec: Spec{Width: 5120, Height: 1440, FPS: 120, HDR: false}},
		{name: "ultrawide-sub60", spec: Spec{Width: 5120, Height: 1440, FPS: 30, HDR: false}},
	}

	seenNames := map[string]Spec{}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			raw, err := Build(tc.spec)
			if err != nil {
				t.Fatalf("Build(%+v) failed: %v", tc.spec, err)
			}
			if len(raw) != Size {
				t.Fatalf("len(raw) = %d, want %d", len(raw), Size)
			}
			for blk := 0; blk < 3; blk++ {
				if !blockChecksumOK(raw[blk*128 : (blk+1)*128]) {
					t.Errorf("block %d checksum failed", blk)
				}
			}
			if raw[126] != 2 {
				t.Errorf("extension count = %d, want 2", raw[126])
			}

			// DisplayPort digital input byte: 10-bit (0xB5) for HDR, 8-bit (0xA5) for SDR.
			wantInput := byte(0xA5)
			if tc.spec.HDR {
				wantInput = 0xB5
			}
			if raw[20] != wantInput {
				t.Errorf("digital input byte = 0x%02x, want 0x%02x", raw[20], wantInput)
			}

			// Base DTD 1 must encode a valid non-zero pixel clock <= 655.35 MHz and non-overflowing width.
			dtd := raw[54:72]
			dtdClk10kHz := int(binary.LittleEndian.Uint16(dtd[0:2]))
			if dtdClk10kHz <= 0 || dtdClk10kHz > 65535 {
				t.Errorf("invalid base DTD clock %d", dtdClk10kHz)
			}
			dtdWidth := int(dtd[2]) | (int(dtd[4]>>4) << 8)
			if tc.spec.Width <= 4095 && dtdWidth != tc.spec.Width {
				t.Errorf("base DTD width = %d, want %d", dtdWidth, tc.spec.Width)
			}
			if tc.spec.Width > 4095 && dtdWidth == tc.spec.Width&0xFFF {
				t.Errorf("base DTD width %d looks truncated from %d", dtdWidth, tc.spec.Width)
			}
			// Base fallback DTD must never exceed requested FPS (otherwise a 60 Hz fallback
			// outranks sub-60 Hz DisplayID modes in Gamescope's >=60 Hz mode comparator).
			dtdHBlank := int(dtd[3]) | (int(dtd[4]&0x0F) << 8)
			dtdHeight := int(dtd[5]) | (int(dtd[7]>>4) << 8)
			dtdVBlank := int(dtd[6]) | (int(dtd[7]&0x0F) << 8)
			dtdRefresh := float64(dtdClk10kHz*10000) / float64((dtdWidth+dtdHBlank)*(dtdHeight+dtdVBlank))
			if dtdRefresh > float64(tc.spec.FPS)+0.5 {
				t.Errorf("base DTD refresh %.2f Hz exceeds requested %d FPS", dtdRefresh, tc.spec.FPS)
			}

			// Product name must be unique across modes so Gamescope does not collide saved modes.
			prodName := strings.TrimSpace(string(raw[77:90]))
			if prev, exists := seenNames[prodName]; exists {
				t.Errorf("product name %q collided between %+v and %+v", prodName, prev, tc.spec)
			}
			seenNames[prodName] = tc.spec

			// CTA block must NEVER include HDMI VSDB (00-0C-03) or HDMI Forum VSDB (C4-5D-D8),
			// otherwise amdgpu switches SIGNAL_TYPE_VIRTUAL to SIGNAL_TYPE_HDMI_TYPE_A.
			cta := raw[128:256]
			if cta[0] != 0x02 || cta[1] != 0x03 {
				t.Errorf("CTA header = %x, want 02 03", cta[:2])
			}
			dtdOffset := int(cta[2])
			ctaPayload := cta[4:dtdOffset]
			if bytes.Contains(ctaPayload, []byte{0x03, 0x0C, 0x00}) {
				t.Errorf("CTA payload contains HDMI VSDB OUI (00-0C-03)")
			}
			if bytes.Contains(ctaPayload, []byte{0xD8, 0x5D, 0xC4}) {
				t.Errorf("CTA payload contains HDMI Forum VSDB OUI (C4-5D-D8)")
			}

			hasColorimetry := bytes.Contains(ctaPayload, []byte{0xE3, 0x05, 0xC0, 0x00})
			hasHDR := bytes.Contains(ctaPayload, []byte{0xE6, 0x06, 0x05, 0x01})
			if tc.spec.HDR && (!hasColorimetry || !hasHDR) {
				t.Errorf("HDR EDID missing BT.2020 colorimetry (%v) or HDR static metadata (%v)", hasColorimetry, hasHDR)
			}
			if !tc.spec.HDR && (hasColorimetry || hasHDR) {
				t.Errorf("SDR EDID must not advertise HDR colorimetry (%v) or HDR metadata (%v)", hasColorimetry, hasHDR)
			}

			// DisplayID 2.0 Type VII block: rev 0, preferred bit set, exact target active dimensions, inner checksum valid.
			did := raw[256:384]
			if did[0] != 0x70 || did[1] != 0x20 {
				t.Errorf("DisplayID header = %x, want 70 20", did[:2])
			}
			sec := did[1:]
			if sec[4] != 0x22 || sec[5] != 0x00 || sec[6] != 20 {
				t.Errorf("DisplayID Type VII header = %x, want 22 00 14", sec[4:7])
			}
			if sec[10]&0x80 == 0 {
				t.Errorf("DisplayID Type VII preferred bit not set: flags=0x%02x", sec[10])
			}
			gotW := int(binary.LittleEndian.Uint16(sec[11:13])) + 1
			gotH := int(binary.LittleEndian.Uint16(sec[19:21])) + 1
			if gotW != tc.spec.Width || gotH != tc.spec.Height {
				t.Errorf("DisplayID active size = %dx%d, want %dx%d", gotW, gotH, tc.spec.Width, tc.spec.Height)
			}
			if !blockChecksumOK(sec[:28]) {
				t.Errorf("DisplayID inner checksum failed")
			}
		})
	}
}

func TestBuildRejectsInvalidSpecs(t *testing.T) {
	bad := []Spec{
		{Width: 0, Height: 1080, FPS: 60},
		{Width: 639, Height: 480, FPS: 60},
		{Width: 1921, Height: 1080, FPS: 60},
		{Width: 1920, Height: 1081, FPS: 60},
		{Width: 8000, Height: 4320, FPS: 60},
		{Width: 1920, Height: 1080, FPS: 10},
		{Width: 1920, Height: 1080, FPS: 300},
	}
	for _, spec := range bad {
		if _, err := Build(spec); err == nil {
			t.Errorf("Build(%+v) unexpectedly succeeded", spec)
		}
	}
}
