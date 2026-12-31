package edid

import (
	"fmt"
	"math"
)

// Size is the fixed 3-block EDID length (Base 1.4 + CTA-861 + DisplayID 2.0).
// Keeping the byte length constant avoids amdgpu's edid_override copy reusing a stale length.
const Size = 384

const (
	MinWidth  = 640
	MaxWidth  = 7680
	MinHeight = 480
	MaxHeight = 4320
	MinFPS    = 24
	MaxFPS    = 240
)

// Spec describes a single target virtual display mode.
type Spec struct {
	Width  int
	Height int
	FPS    int
	HDR    bool
}

type timing struct {
	ha, hb, hfp, hsw int
	va, vb, vfp, vsw int
	khz              int
}

// Validate checks Spec bounds before constructing an EDID.
func (s Spec) Validate() error {
	if s.Width < MinWidth || s.Width > MaxWidth || s.Width%2 != 0 {
		return fmt.Errorf("width %d must be even and within [%d, %d]", s.Width, MinWidth, MaxWidth)
	}
	if s.Height < MinHeight || s.Height > MaxHeight || s.Height%2 != 0 {
		return fmt.Errorf("height %d must be even and within [%d, %d]", s.Height, MinHeight, MaxHeight)
	}
	if s.FPS < MinFPS || s.FPS > MaxFPS {
		return fmt.Errorf("fps %d must be within [%d, %d]", s.FPS, MinFPS, MaxFPS)
	}
	return nil
}

// rb2 computes CVT 1.2 Reduced Blanking v2 timing parameters.
func rb2(w, h, hz int) timing {
	hp := (1e6/float64(hz) - 460) / float64(h)
	vbi := int(math.Floor(460/hp)) + 1
	if vbi < 15 {
		vbi = 15
	}
	khz := int(float64(hz) * float64(h+vbi) * float64(w+80) / 1000)
	return timing{
		ha:  w,
		hb:  80,
		hfp: 8,
		hsw: 32,
		va:  h,
		vb:  vbi,
		vfp: vbi - 14,
		vsw: 8,
		khz: khz,
	}
}

func checksum(b []byte) byte {
	var s byte
	for _, x := range b {
		s += x
	}
	return -s
}

func encodeDTD(t timing, mmw, mmh int) []byte {
	c := t.khz / 10
	return []byte{
		byte(c), byte(c >> 8),
		byte(t.ha), byte(t.hb), byte(t.ha>>8<<4 | t.hb>>8),
		byte(t.va), byte(t.vb), byte(t.va>>8<<4 | t.vb>>8),
		byte(t.hfp), byte(t.hsw),
		byte((t.vfp&15)<<4 | t.vsw&15),
		byte(t.hfp>>8<<6 | t.hsw>>8<<4 | (t.vfp>>4&3)<<2 | t.vsw>>4&3),
		byte(mmw), byte(mmh), byte(mmw>>8<<4 | mmh>>8),
		0, 0, 0x1a,
	}
}

func baseTiming(s Spec) timing {
	fallbackFPS := 60
	if s.FPS < fallbackFPS {
		fallbackFPS = s.FPS
	}
	// EDID 1.4 DTD active dimensions are 12-bit (max 4095) and clock is 16-bit (max 655.35 MHz).
	if s.Width > 4095 || s.Height > 4095 {
		return rb2(1920, 1080, fallbackFPS)
	}
	base := rb2(s.Width, s.Height, s.FPS)
	for r := s.FPS; r > MinFPS && (base.khz > 655350 || base.vfp > 63 || base.vsw > 63); {
		r--
		base = rb2(s.Width, s.Height, r)
	}
	if base.khz > 655350 || base.vfp > 63 || base.vsw > 63 {
		return rb2(1920, 1080, fallbackFPS)
	}
	return base
}

func productName(s Spec) string {
	mode := "s"
	if s.HDR {
		mode = "h"
	}
	return fmt.Sprintf("%dx%d%s%d", s.Width, s.Height, mode, s.FPS)
}

// Build returns a DisplayPort-only 384-byte EDID for Spec.
// HDMI VSDBs are intentionally omitted so amdgpu keeps SIGNAL_TYPE_VIRTUAL on empty DP connectors.
func Build(s Spec) ([]byte, error) {
	if err := s.Validate(); err != nil {
		return nil, err
	}

	full := rb2(s.Width, s.Height, s.FPS)
	if full.khz <= 0 || full.khz > 0xFFFFFF {
		return nil, fmt.Errorf("computed pixel clock %d kHz out of DisplayID 24-bit range", full.khz)
	}
	base := baseTiming(s)

	mmw := 600
	mmh := mmw * base.va / base.ha
	if mmh < 100 {
		mmh = 100
	}
	if mmh > 2500 {
		mmh = 2500
	}
	cmw := byte(mmw / 10)
	cmh := byte((mmh + 9) / 10)

	e := make([]byte, Size)

	// Block 0: EDID 1.4 base block.
	// Digital input: 0xA5 = 8-bit DisplayPort, 0xB5 = 10-bit DisplayPort.
	inputByte := byte(0xA5)
	if s.HDR {
		inputByte = 0xB5
	}
	copy(e, []byte{
		0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00,
		0x4C, 0x2E, // Manufacturer ID "SAN"
		0x01, 0x00, // Product code
		0x01, 0x00, 0x00, 0x00, // Serial
		0x01, 36, // Week 1, year 2026
		0x01, 0x04, // EDID 1.4
		inputByte,
		cmw, cmh,
		120,  // Gamma 2.2
		0x06, // Preferred timing in DTD 1, continuous frequency
	})
	// sRGB chromaticity coordinates + zero established timings.
	copy(e[25:], []byte{0xEE, 0x91, 0xA3, 0x54, 0x4C, 0x99, 0x26, 0x0F, 0x50, 0x54, 0, 0, 0})
	for i := 38; i < 54; i++ {
		e[i] = 0x01
	}

	// Descriptor 1: base DTD.
	copy(e[54:], encodeDTD(base, mmw, mmh))

	// Descriptor 2: unique Display Product Name (13-byte ASCII field).
	name := productName(s)
	var nameField [13]byte
	for i := range nameField {
		nameField[i] = ' '
	}
	copy(nameField[:], name)
	if len(name) < len(nameField) {
		nameField[len(name)] = '\n'
	}
	copy(e[72:], []byte{0, 0, 0, 0xFC, 0})
	copy(e[77:], nameField[:])

	// Descriptors 3 & 4: dummy descriptors.
	copy(e[90:], []byte{0, 0, 0, 0x10, 0})
	copy(e[108:], []byte{0, 0, 0, 0x10, 0})

	e[126] = 2 // CTA-861 + DisplayID
	e[127] = checksum(e[:127])

	// Block 1: CTA-861 rev 3 (no HDMI VSDB / HF-VSDB so amdgpu stays on SIGNAL_TYPE_VIRTUAL).
	cta := e[128:256]
	copy(cta, []byte{0x02, 0x03, 0x04, 0x40})
	payload := cta[4:4]
	// LPCM 2ch audio + speaker allocation (FL/FR) + video capability data block.
	payload = append(payload, 0x23, 0x09, 0x07, 0x07, 0x83, 0x01, 0x00, 0x00)
	payload = append(payload, 0xE2, 0x00, 0x00)
	if s.HDR {
		// Colorimetry (BT.2020 RGB + YCC) + HDR Static Metadata (SDR + SMPTE ST 2084 PQ, Static Type 1).
		payload = append(payload, 0xE3, 0x05, 0xC0, 0x00)
		payload = append(payload, 0xE6, 0x06, 0x05, 0x01, 0x78, 0x5A, 0x1A)
	}
	cta[2] = byte(4 + len(payload))
	cta[127] = checksum(cta[:127])

	// Block 2: DisplayID 2.0 with Type VII Detailed Timing (rev 0 preserves preferred-mode bit 7).
	did := e[256:384]
	did[0] = 0x70
	sec := did[1:]
	copy(sec, []byte{
		0x20, // DisplayID 2.0
		23,   // Payload bytes (3-byte block header + 20-byte Type VII timing)
		0x04, // Primary display product type
		0x00, // Extension count
		0x22, // Type VII Detailed Timing Data Block
		0x00, // Block revision 0 (required by Linux drm_edid.c for preferred bit 7)
		20,   // Payload length
	})
	clk := full.khz - 1
	sec[7] = byte(clk)
	sec[8] = byte(clk >> 8)
	sec[9] = byte(clk >> 16)
	sec[10] = 0x88 // Preferred timing (bit 7) + positive sync polarity

	putLE16 := func(off, v int) {
		sec[off] = byte(v)
		sec[off+1] = byte(v >> 8)
	}
	putLE16(11, full.ha-1)
	putLE16(13, full.hb-1)
	putLE16(15, (full.hfp-1)|0x8000)
	putLE16(17, full.hsw-1)
	putLE16(19, full.va-1)
	putLE16(21, full.vb-1)
	putLE16(23, full.vfp-1)
	putLE16(25, full.vsw-1)
	sec[27] = checksum(sec[:27])
	did[127] = checksum(did[:127])

	return e, nil
}
