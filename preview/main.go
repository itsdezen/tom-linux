package main

import (
	"bytes"
	_ "embed"
	"encoding/binary"
	"fmt"
	"image"
	_ "image/png"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

//go:embed logo.png
var logoPNG []byte

type Color struct{ R, G, B uint8 }

var (
	colPaper    = Color{246, 243, 236}
	colInk      = Color{26, 32, 38}
	colMuted    = Color{104, 113, 122}
	colAccent   = Color{217, 119, 6}
	colAccentBg = Color{255, 237, 213}
	colCard     = Color{255, 255, 255}
	colBorder   = Color{222, 216, 204}
	colDark     = Color{15, 23, 32}
	colDark2    = Color{24, 35, 46}
	colCream    = Color{250, 247, 240}
	colGreen    = Color{22, 163, 74}
	colGreenBg  = Color{220, 252, 231}
	colRed      = Color{185, 28, 28}
	colRedBg    = Color{254, 226, 226}
	colWhite    = Color{255, 255, 255}
)

type Logo struct {
	W, H  int
	Alpha []uint8
}

func loadLogo() *Logo {
	img, _, err := image.Decode(bytes.NewReader(logoPNG))
	if err != nil {
		return &Logo{}
	}
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	alpha := make([]uint8, w*h)
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			_, _, _, a := img.At(b.Min.X+x, b.Min.Y+y).RGBA()
			alpha[y*w+x] = uint8(a >> 8)
		}
	}
	return &Logo{W: w, H: h, Alpha: alpha}
}

type Screen struct {
	W, H, Stride, BPP int
	Buf               []byte
	mmap              []byte
	fd                int
}

func openScreen() (*Screen, error) {
	deadline := time.Now().Add(8 * time.Second)
	for {
		if _, err := os.Stat("/dev/fb0"); err == nil {
			break
		}
		if time.Now().After(deadline) {
			return nil, fmt.Errorf("/dev/fb0 not available")
		}
		time.Sleep(100 * time.Millisecond)
	}
	vdata, err := os.ReadFile("/sys/class/graphics/fb0/virtual_size")
	if err != nil {
		return nil, err
	}
	parts := strings.Split(strings.TrimSpace(string(vdata)), ",")
	if len(parts) != 2 {
		return nil, fmt.Errorf("bad virtual_size: %q", string(vdata))
	}
	w, err1 := strconv.Atoi(strings.TrimSpace(parts[0]))
	h, err2 := strconv.Atoi(strings.TrimSpace(parts[1]))
	if err1 != nil || err2 != nil || w <= 0 || h <= 0 {
		return nil, fmt.Errorf("bad framebuffer size: %q", string(vdata))
	}
	bpp := 32
	if data, err := os.ReadFile("/sys/class/graphics/fb0/bits_per_pixel"); err == nil {
		if v, e := strconv.Atoi(strings.TrimSpace(string(data))); e == nil && v > 0 {
			bpp = v
		}
	}
	stride := w * bpp / 8
	if data, err := os.ReadFile("/sys/class/graphics/fb0/stride"); err == nil {
		if v, e := strconv.Atoi(strings.TrimSpace(string(data))); e == nil && v > 0 {
			stride = v
		}
	}
	f, err := os.OpenFile("/dev/fb0", os.O_RDWR, 0)
	if err != nil {
		return nil, err
	}
	mm, err := syscall.Mmap(int(f.Fd()), 0, stride*h, syscall.PROT_READ|syscall.PROT_WRITE, syscall.MAP_SHARED)
	if err != nil {
		f.Close()
		return nil, err
	}
	s := &Screen{W: w, H: h, Stride: stride, BPP: bpp, Buf: make([]byte, w*h*4), mmap: mm, fd: int(f.Fd())}
	serialLog(fmt.Sprintf("framebuffer %dx%d bpp=%d stride=%d", w, h, bpp, stride))
	return s, nil
}

func (s *Screen) Present() {
	if s.W <= 0 || s.H <= 0 {
		return
	}
	switch s.BPP {
	case 32:
		rowBytes := s.W * 4
		for y := 0; y < s.H; y++ {
			dst := y * s.Stride
			src := y * rowBytes
			if dst+rowBytes <= len(s.mmap) && src+rowBytes <= len(s.Buf) {
				copy(s.mmap[dst:dst+rowBytes], s.Buf[src:src+rowBytes])
			}
		}
	case 16:
		for y := 0; y < s.H; y++ {
			for x := 0; x < s.W; x++ {
				i := (y*s.W + x) * 4
				r, g, b := uint16(s.Buf[i+2]), uint16(s.Buf[i+1]), uint16(s.Buf[i])
				v := (r>>3)<<11 | (g>>2)<<5 | (b >> 3)
				o := y*s.Stride + x*2
				if o+1 < len(s.mmap) {
					s.mmap[o] = byte(v)
					s.mmap[o+1] = byte(v >> 8)
				}
			}
		}
	}
}

func (s *Screen) setPixel(x, y int, c Color) {
	if x < 0 || y < 0 || x >= s.W || y >= s.H {
		return
	}
	i := (y*s.W + x) * 4
	s.Buf[i] = c.B
	s.Buf[i+1] = c.G
	s.Buf[i+2] = c.R
	s.Buf[i+3] = 0
}

func (s *Screen) blendPixel(x, y int, c Color, alpha uint8) {
	if x < 0 || y < 0 || x >= s.W || y >= s.H || alpha == 0 {
		return
	}
	if alpha == 255 {
		s.setPixel(x, y, c)
		return
	}
	i := (y*s.W + x) * 4
	a := int(alpha)
	ia := 255 - a
	s.Buf[i] = uint8((int(c.B) * a / 255) + (int(s.Buf[i]) * ia / 255))
	s.Buf[i+1] = uint8((int(c.G) * a / 255) + (int(s.Buf[i+1]) * ia / 255))
	s.Buf[i+2] = uint8((int(c.R) * a / 255) + (int(s.Buf[i+2]) * ia / 255))
	s.Buf[i+3] = 0
}

func (s *Screen) fillRect(x, y, w, h int, c Color) {
	if x < 0 {
		w += x
		x = 0
	}
	if y < 0 {
		h += y
		y = 0
	}
	if x+w > s.W {
		w = s.W - x
	}
	if y+h > s.H {
		h = s.H - y
	}
	if w <= 0 || h <= 0 {
		return
	}
	row := make([]byte, w*4)
	for i := 0; i < w; i++ {
		row[i*4] = c.B
		row[i*4+1] = c.G
		row[i*4+2] = c.R
		row[i*4+3] = 0
	}
	for yy := y; yy < y+h; yy++ {
		copy(s.Buf[(yy*s.W+x)*4:(yy*s.W+x+w)*4], row)
	}
}

func (s *Screen) fillRoundRect(x, y, w, h, r int, c Color) {
	if r <= 0 {
		s.fillRect(x, y, w, h, c)
		return
	}
	if r > w/2 {
		r = w / 2
	}
	if r > h/2 {
		r = h / 2
	}
	s.fillRect(x+r, y, w-2*r, h, c)
	s.fillRect(x, y+r, r, h-2*r, c)
	s.fillRect(x+w-r, y+r, r, h-2*r, c)
	for dy := 0; dy < r; dy++ {
		dx := int(math.Sqrt(float64(r*r - (r-dy-1)*(r-dy-1))))
		left := r - dx
		s.fillRect(x+left, y+dy, dx, 1, c)
		s.fillRect(x+w-r, y+dy, dx, 1, c)
		s.fillRect(x+left, y+h-dy-1, dx, 1, c)
		s.fillRect(x+w-r, y+h-dy-1, dx, 1, c)
	}
}

func (s *Screen) drawLogo(l *Logo, x, y, size int, c Color) {
	if l == nil || l.W == 0 {
		return
	}
	for dy := 0; dy < size; dy++ {
		sy := dy * l.H / size
		if sy >= l.H {
			sy = l.H - 1
		}
		for dx := 0; dx < size; dx++ {
			sx := dx * l.W / size
			if sx >= l.W {
				sx = l.W - 1
			}
			a := l.Alpha[sy*l.W+sx]
			if a > 0 {
				s.blendPixel(x+dx, y+dy, c, a)
			}
		}
	}
}

func glyphFor(r rune) [7]string {
	if g, ok := font5x7[r]; ok {
		return g
	}
	if g, ok := font5x7['?']; ok {
		return g
	}
	return [7]string{".", ".", ".", ".", ".", ".", "."}
}

func textWidth(text string, scale int) int {
	if text == "" {
		return 0
	}
	n := len([]rune(text))
	return n*6*scale - scale
}

func (s *Screen) text(x, y int, text string, c Color, scale int) {
	if scale < 1 {
		scale = 1
	}
	cx := x
	for _, r := range text {
		g := glyphFor(r)
		for row := 0; row < 7; row++ {
			line := g[row]
			for col := 0; col < 5 && col < len(line); col++ {
				if line[col] == '#' {
					s.fillRect(cx+col*scale, y+row*scale, scale, scale, c)
				}
			}
		}
		cx += 6 * scale
	}
}

func (s *Screen) textCentered(cx, y int, text string, c Color, scale int) {
	s.text(cx-textWidth(text, scale)/2, y, text, c, scale)
}

func (s *Screen) textRight(rightX, y int, text string, c Color, scale int) {
	s.text(rightX-textWidth(text, scale), y, text, c, scale)
}

func (s *Screen) paragraph(x, y, maxWidth int, text string, c Color, scale int) int {
	words := strings.Fields(text)
	line := ""
	lineH := 9 * scale
	for _, w := range words {
		candidate := w
		if line != "" {
			candidate = line + " " + w
		}
		if textWidth(candidate, scale) > maxWidth && line != "" {
			s.text(x, y, line, c, scale)
			y += lineH
			line = w
		} else {
			line = candidate
		}
	}
	if line != "" {
		s.text(x, y, line, c, scale)
		y += lineH
	}
	return y
}

// --- input -----------------------------------------------------------------

type UIEvent struct {
	Kind  string
	Code  uint16
	Value int32
	X, Y  int
}

func normalizeAbs(v, min, max int32) int {
	if max <= min {
		return 0
	}
	n := int(int64(v-min) * 32767 / int64(max-min))
	if n < 0 {
		return 0
	}
	if n > 32767 {
		return 32767
	}
	return n
}

func queryAbs(fd int, axis uint16) (min, max int32) {
	var info [6]int32
	const eviocgabsBase = 0x80184540
	_, _, errno := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), uintptr(eviocgabsBase+uintptr(axis)), uintptr(unsafe.Pointer(&info[0])))
	if errno != 0 || info[2] <= info[1] {
		return 0, 32767
	}
	return info[1], info[2]
}

func readInputDevice(path string, ch chan<- UIEvent) {
	fd, err := syscall.Open(path, syscall.O_RDONLY, 0)
	if err != nil {
		return
	}
	defer syscall.Close(fd)
	xMin, xMax := queryAbs(fd, 0)
	yMin, yMax := queryAbs(fd, 1)
	buf := make([]byte, 24)
	for {
		n, err := syscall.Read(fd, buf)
		if err != nil {
			if err == syscall.EINTR || err == syscall.EAGAIN {
				time.Sleep(10 * time.Millisecond)
				continue
			}
			return
		}
		if n < 24 {
			continue
		}
		typ := binary.LittleEndian.Uint16(buf[16:18])
		code := binary.LittleEndian.Uint16(buf[18:20])
		val := int32(binary.LittleEndian.Uint32(buf[20:24]))
		switch typ {
		case 1: // EV_KEY
			if code == 272 || code == 330 { // BTN_LEFT / BTN_TOUCH
				if val == 1 {
					ch <- UIEvent{Kind: "button", Value: 1}
				} else if val == 0 {
					ch <- UIEvent{Kind: "button", Value: 0}
				}
			} else if code < 256 {
				ch <- UIEvent{Kind: "key", Code: code, Value: val}
			}
		case 2: // EV_REL
			if code == 0 {
				ch <- UIEvent{Kind: "rel", X: int(val)}
			} else if code == 1 {
				ch <- UIEvent{Kind: "rel", Y: int(val)}
			}
		case 3: // EV_ABS
			if code == 0 {
				ch <- UIEvent{Kind: "abs", X: normalizeAbs(val, xMin, xMax), Y: -1}
			} else if code == 1 {
				ch <- UIEvent{Kind: "abs", X: -1, Y: normalizeAbs(val, yMin, yMax)}
			}
		}
	}
}

func startInput(ch chan<- UIEvent) {
	seen := map[string]bool{}
	for {
		if matches, err := filepath.Glob("/dev/input/event*"); err == nil {
			for _, p := range matches {
				if !seen[p] {
					seen[p] = true
					go readInputDevice(p, ch)
				}
			}
		}
		time.Sleep(500 * time.Millisecond)
	}
}

func main() {
	mode := "live"
	configPath := ""
	for i := 1; i < len(os.Args); i++ {
		switch os.Args[i] {
		case "--mode":
			if i+1 < len(os.Args) {
				mode = os.Args[i+1]
				i++
			}
		case "--config":
			if i+1 < len(os.Args) {
				configPath = os.Args[i+1]
				i++
			}
		}
	}
	serialLog("ui starting mode=" + mode)
	scr, err := openScreen()
	if err != nil {
		serialLog("fatal: " + err.Error())
		os.Exit(1)
	}
	logo := loadLogo()
	app := newApp(scr, logo, mode, configPath)
	events := make(chan UIEvent, 128)
	go startInput(events)

	app.start()
	app.draw()

	shift := false
	rawX, rawY := 16384, 16384
	ticker := time.NewTicker(100 * time.Millisecond)
	for {
		select {
		case ev := <-events:
			switch ev.Kind {
			case "key":
				if ev.Code == 42 || ev.Code == 54 {
					shift = ev.Value != 0
					continue
				}
				if ev.Value != 1 && ev.Value != 2 {
					continue
				}
				name, r := translateKey(ev.Code, shift)
				if name != "" || r != 0 {
					app.handleKey(name, r)
					app.drawIfDirty()
				}
			case "abs":
				if ev.X >= 0 {
					rawX = ev.X
				}
				if ev.Y >= 0 {
					rawY = ev.Y
				}
				app.curX = rawX * (scr.W - 1) / 32767
				app.curY = rawY * (scr.H - 1) / 32767
				app.dirty = true
			case "rel":
				app.curX += ev.X * 2
				app.curY += ev.Y * 2
				if app.curX < 0 {
					app.curX = 0
				}
				if app.curY < 0 {
					app.curY = 0
				}
				if app.curX >= scr.W {
					app.curX = scr.W - 1
				}
				if app.curY >= scr.H {
					app.curY = scr.H - 1
				}
				app.dirty = true
			case "button":
				if ev.Value == 1 {
					app.handleClick(app.curX, app.curY)
					app.drawIfDirty()
				}
			}
		case msg := <-app.installCh:
			app.handleInstallMsg(msg)
			app.drawIfDirty()
		case <-ticker.C:
			if app.tick() {
				app.drawIfDirty()
			}
		}
	}
}

func translateKey(code uint16, shift bool) (name string, r rune) {
	switch code {
	case 1:
		return "esc", 0
	case 14:
		return "backspace", 0
	case 15:
		return "tab", 0
	case 28, 96:
		return "enter", 0
	case 103:
		return "up", 0
	case 105:
		return "left", 0
	case 106:
		return "right", 0
	case 108:
		return "down", 0
	case 111:
		return "delete", 0
	case 57:
		if shift {
			return "space", ' '
		}
		return "space", ' '
	}
	type pair struct{ lo, hi rune }
	table := map[uint16]pair{
		2: {'1', '!'}, 3: {'2', '@'}, 4: {'3', '#'}, 5: {'4', '$'}, 6: {'5', '%'},
		7: {'6', '^'}, 8: {'7', '&'}, 9: {'8', '*'}, 10: {'9', '('}, 11: {'0', ')'},
		12: {'-', '_'}, 13: {'=', '+'},
		16: {'q', 'Q'}, 17: {'w', 'W'}, 18: {'e', 'E'}, 19: {'r', 'R'}, 20: {'t', 'T'},
		21: {'y', 'Y'}, 22: {'u', 'U'}, 23: {'i', 'I'}, 24: {'o', 'O'}, 25: {'p', 'P'},
		26: {'[', '{'}, 27: {']', '}'}, 43: {'\\', '|'},
		30: {'a', 'A'}, 31: {'s', 'S'}, 32: {'d', 'D'}, 33: {'f', 'F'}, 34: {'g', 'G'},
		35: {'h', 'H'}, 36: {'j', 'J'}, 37: {'k', 'K'}, 38: {'l', 'L'},
		39: {';', ':'}, 40: {'\'', '"'}, 41: {'`', '~'},
		44: {'z', 'Z'}, 45: {'x', 'X'}, 46: {'c', 'C'}, 47: {'v', 'V'}, 48: {'b', 'B'},
		49: {'n', 'N'}, 50: {'m', 'M'}, 51: {',', '<'}, 52: {'.', '>'}, 53: {'/', '?'},
	}
	if p, ok := table[code]; ok {
		if shift {
			return "", p.hi
		}
		return "", p.lo
	}
	return "", 0
}
