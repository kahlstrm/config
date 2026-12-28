package main

import (
	"fmt"
	"os"
	"syscall"
)

const (
	oledWidth = 128
	maxCols   = oledWidth / 6 // 5px glyph + 1px gap = 21 columns
	i2cSlave  = 0x0703        // Linux I2C_SLAVE ioctl
)

// Canvas is a 1-bit SSD1306 framebuffer laid out in horizontal addressing pages (8 vertical pixels/byte).
type Canvas struct {
	Width  int
	Height int
	Pages  int
	Buf    []byte
}

func NewCanvas(height int) (*Canvas, error) {
	if height != 32 && height != 64 {
		return nil, fmt.Errorf("unsupported OLED height %d (want 32 or 64)", height)
	}
	pages := height / 8
	return &Canvas{
		Width:  oledWidth,
		Height: height,
		Pages:  pages,
		Buf:    make([]byte, oledWidth*pages),
	}, nil
}

func (c *Canvas) Clear() {
	clear(c.Buf)
}

func (c *Canvas) SetPixel(x, y int, on bool) {
	if x < 0 || x >= c.Width || y < 0 || y >= c.Height {
		return
	}
	idx := (y/8)*c.Width + x
	mask := byte(1 << uint(y%8))
	if on {
		c.Buf[idx] |= mask
	} else {
		c.Buf[idx] &^= mask
	}
}

// DrawText draws ASCII text on character row (0..Pages-1), truncating cleanly at the display edge.
func (c *Canvas) DrawText(row int, text string) {
	if row < 0 || row >= c.Pages {
		return
	}
	base := row * c.Width
	x := 0
	for _, r := range text {
		if x+5 > c.Width {
			break
		}
		g := glyphFor(r)
		for col := 0; col < 5; col++ {
			c.Buf[base+x+col] = g[col]
		}
		x += 6
	}
}

// InitCommands returns the SSD1306 initialization command bytes for a 128x32 or 128x64 panel.
func InitCommands(height int) ([]byte, error) {
	var comPins byte
	switch height {
	case 32:
		comPins = 0x02
	case 64:
		comPins = 0x12
	default:
		return nil, fmt.Errorf("unsupported OLED height %d (want 32 or 64)", height)
	}
	return []byte{
		0xAE,             // Display off
		0xD5, 0x80,       // Display clock divide
		0xA8, byte(height - 1), // Multiplex ratio
		0xD3, 0x00,       // Display offset = 0
		0x40,             // Start line = 0
		0x8D, 0x14,       // Enable charge pump
		0x20, 0x00,       // Horizontal addressing mode
		0xA1,             // Segment remap (col 127 mapped to SEG0)
		0xC8,             // COM output scan direction remapped
		0xDA, comPins,    // COM pins hardware config
		0x81, 0x7F,       // Contrast
		0xD9, 0xF1,       // Pre-charge period
		0xDB, 0x40,       // VCOMH deselect level
		0xA4,             // Display follows RAM
		0xA6,             // Normal (non-inverted) display
		0x2E,             // Deactivate scroll
		0xAF,             // Display on
	}, nil
}

// Display is the minimal interface used by the daemon loop and unit tests.
type Display interface {
	Render(c *Canvas) error
	Off() error
	Close() error
}

// I2CDisplay drives an SSD1306 controller over a Linux /dev/i2c-* character device.
type I2CDisplay struct {
	file   *os.File
	height int
}

func OpenI2CDisplay(device string, addr uint8, height int) (*I2CDisplay, error) {
	initCmds, err := InitCommands(height)
	if err != nil {
		return nil, err
	}
	f, err := os.OpenFile(device, os.O_RDWR, 0)
	if err != nil {
		return nil, fmt.Errorf("open %s: %w", device, err)
	}
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), i2cSlave, uintptr(addr)); errno != 0 {
		_ = f.Close()
		return nil, fmt.Errorf("ioctl I2C_SLAVE 0x%02x on %s: %w", addr, device, errno)
	}
	d := &I2CDisplay{file: f, height: height}
	if err := d.writeCommands(initCmds); err != nil {
		_ = f.Close()
		return nil, fmt.Errorf("init SSD1306: %w", err)
	}
	return d, nil
}

func (d *I2CDisplay) writeCommands(cmds []byte) error {
	payload := make([]byte, 1+len(cmds))
	payload[0] = 0x00 // Co=0, D/C#=0 (command stream)
	copy(payload[1:], cmds)
	n, err := d.file.Write(payload)
	if err != nil {
		return err
	}
	if n != len(payload) {
		return fmt.Errorf("short I2C command write: %d/%d bytes", n, len(payload))
	}
	return nil
}

func (d *I2CDisplay) Render(c *Canvas) error {
	setWindow := []byte{
		0x21, 0x00, byte(c.Width - 1), // Column range
		0x22, 0x00, byte(c.Pages - 1), // Page range
	}
	if err := d.writeCommands(setWindow); err != nil {
		return fmt.Errorf("set window: %w", err)
	}
	// Send one 128-byte page per I2C transaction to stay well within SMBus/I2C controller limits.
	chunk := make([]byte, 1+c.Width)
	chunk[0] = 0x40 // Co=0, D/C#=1 (data stream)
	for p := 0; p < c.Pages; p++ {
		off := p * c.Width
		copy(chunk[1:], c.Buf[off:off+c.Width])
		n, err := d.file.Write(chunk)
		if err != nil {
			return fmt.Errorf("write page %d: %w", p, err)
		}
		if n != len(chunk) {
			return fmt.Errorf("short I2C data write on page %d: %d/%d", p, n, len(chunk))
		}
	}
	return nil
}

func (d *I2CDisplay) Off() error {
	return d.writeCommands([]byte{0xAE})
}

func (d *I2CDisplay) Close() error {
	return d.file.Close()
}
