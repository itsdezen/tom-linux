package main

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"hash/crc32"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf16"
)

const (
	configOffset = int64(80 * 1024 * 1024)
	configSize   = 4096
	configMagic  = "TOMPREVIEW1\n"
	espOffset    = int64(2048 * 512)
	espSize      = int64(64 * 1024 * 1024)
	payloadPath  = "/tom/installed-esp.img.gz"
)

type Config struct {
	Language    string `json:"language"`
	Keyboard    string `json:"keyboard"`
	Super       string `json:"super_position"`
	Timezone    string `json:"timezone"`
	Network     string `json:"network"`
	Disk        string `json:"disk"`
	Username    string `json:"username"`
	Encryption  bool   `json:"encryption"`
	PreviewRoot string `json:"preview_root"`
}

func defaultConfig() Config {
	return Config{
		Language:    "English (United States)",
		Keyboard:    "US English",
		Super:       "Win / Command-like key",
		Timezone:    "UTC",
		Network:     "Offline (skipped)",
		Username:    "tom",
		Encryption:  true,
		PreviewRoot: "Alpine-derived Tom Preview initramfs root (M3 moves to Arch Linux ARM)",
	}
}

type DiskInfo struct {
	Name    string
	Size    string
	Sectors uint64
}

func humanSize(sectors uint64) string {
	bytes := sectors * 512
	gb := float64(bytes) / (1024 * 1024 * 1024)
	if gb >= 1 {
		return fmt.Sprintf("%.1f GB", gb)
	}
	mb := float64(bytes) / (1024 * 1024)
	return fmt.Sprintf("%.0f MB", mb)
}

func detectDisks() []DiskInfo {
	disks := []DiskInfo{}
	entries, err := os.ReadDir("/sys/block")
	if err == nil {
		names := []string{}
		for _, e := range entries {
			n := e.Name()
			if strings.HasPrefix(n, "loop") || strings.HasPrefix(n, "ram") ||
				strings.HasPrefix(n, "sr") || strings.HasPrefix(n, "zram") ||
				strings.HasPrefix(n, "dm-") || strings.HasPrefix(n, "md") {
				continue
			}
			if strings.HasPrefix(n, "vd") || strings.HasPrefix(n, "sd") ||
				strings.HasPrefix(n, "nvme") || strings.HasPrefix(n, "hd") ||
				strings.HasPrefix(n, "xvd") {
				names = append(names, n)
			}
		}
		sort.Strings(names)
		for _, n := range names {
			data, err := os.ReadFile("/sys/block/" + n + "/size")
			var sectors uint64
			if err == nil {
				sectors, _ = strconv.ParseUint(strings.TrimSpace(string(data)), 10, 64)
			}
			if sectors == 0 {
				continue
			}
			disks = append(disks, DiskInfo{Name: "/dev/" + n, Size: humanSize(sectors), Sectors: sectors})
		}
	}
	if len(disks) == 0 {
		disks = append(disks, DiskInfo{Name: "/dev/vda", Size: "8.0 GB", Sectors: 16 * 1024 * 1024})
	}
	return disks
}

func diskSectors(dev string) (uint64, error) {
	name := filepath.Base(dev)
	if data, err := os.ReadFile("/sys/block/" + name + "/size"); err == nil {
		if v, e := strconv.ParseUint(strings.TrimSpace(string(data)), 10, 64); e == nil && v > 0 {
			return v, nil
		}
	}
	return 0, fmt.Errorf("cannot determine size of %s", dev)
}

func writeFullAt(f *os.File, data []byte, off int64) error {
	written := 0
	for written < len(data) {
		n, err := f.WriteAt(data[written:], off+int64(written))
		if err != nil {
			return err
		}
		if n <= 0 {
			return io.ErrShortWrite
		}
		written += n
	}
	return nil
}

func makeGPT(totalSectors uint64, espSectors uint64) (mbr []byte, primary []byte, entries []byte, backup []byte, err error) {
	if totalSectors < 200000 || espSectors == 0 || 2048+espSectors >= totalSectors-64 {
		return nil, nil, nil, nil, fmt.Errorf("target disk too small for Tom Preview (sectors=%d)", totalSectors)
	}
	mbr = make([]byte, 512)
	mbr[446] = 0x00
	mbr[447] = 0x00
	mbr[448] = 0x02
	mbr[449] = 0x00
	mbr[450] = 0xEE
	mbr[451] = 0xFF
	mbr[452] = 0xFF
	mbr[453] = 0xFF
	binary.LittleEndian.PutUint32(mbr[454:458], 1)
	size := totalSectors - 1
	if size > 0xFFFFFFFF {
		size = 0xFFFFFFFF
	}
	binary.LittleEndian.PutUint32(mbr[458:462], uint32(size))
	mbr[510] = 0x55
	mbr[511] = 0xAA

	entries = make([]byte, 128*128)
	typeGUID := [16]byte{0x28, 0x73, 0x2a, 0xc1, 0x1f, 0xf8, 0xd2, 0x11, 0xba, 0x4b, 0x00, 0xa0, 0xc9, 0x3e, 0xc9, 0x3b}
	partGUID := [16]byte{0x54, 0x4f, 0x4d, 0x50, 0x52, 0x45, 0x56, 0x31, 0x99, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22}
	diskGUID := [16]byte{0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff, 0x00}
	entry := entries[:128]
	copy(entry[0:16], typeGUID[:])
	copy(entry[16:32], partGUID[:])
	binary.LittleEndian.PutUint64(entry[32:40], 2048)
	binary.LittleEndian.PutUint64(entry[40:48], 2048+espSectors-1)
	copy(entry[48:56], make([]byte, 8))
	name := utf16.Encode([]rune("Tom Preview"))
	for i, u := range name {
		if 56+i*2+1 < 128 {
			binary.LittleEndian.PutUint16(entry[56+i*2:58+i*2], u)
		}
	}
	entriesCRC := crc32.ChecksumIEEE(entries)

	header := func(current, backupLBA, entriesLBA uint64) []byte {
		h := make([]byte, 512)
		copy(h[0:8], []byte("EFI PART"))
		binary.LittleEndian.PutUint32(h[8:12], 0x00010000)
		binary.LittleEndian.PutUint32(h[12:16], 92)
		binary.LittleEndian.PutUint32(h[16:20], 0)
		binary.LittleEndian.PutUint32(h[20:24], 0)
		binary.LittleEndian.PutUint64(h[24:32], current)
		binary.LittleEndian.PutUint64(h[32:40], backupLBA)
		binary.LittleEndian.PutUint64(h[40:48], 34)
		binary.LittleEndian.PutUint64(h[48:56], totalSectors-34)
		copy(h[56:72], diskGUID[:])
		binary.LittleEndian.PutUint64(h[72:80], entriesLBA)
		binary.LittleEndian.PutUint32(h[80:84], 128)
		binary.LittleEndian.PutUint32(h[84:88], 128)
		binary.LittleEndian.PutUint32(h[88:92], entriesCRC)
		crc := crc32.ChecksumIEEE(h[0:92])
		binary.LittleEndian.PutUint32(h[16:20], crc)
		return h
	}
	primary = header(1, totalSectors-1, 2)
	backup = header(totalSectors-1, 1, totalSectors-33)
	return mbr, primary, entries, backup, nil
}

func writeDiskConfig(f *os.File, cfg Config) error {
	data, err := json.MarshalIndent(cfg, "", "  ")
	if err != nil {
		return err
	}
	buf := make([]byte, configSize)
	copy(buf, []byte(configMagic))
	copy(buf[len(configMagic):], data)
	return writeFullAt(f, buf, configOffset)
}

func loadConfigFile(path string) (Config, bool) {
	if path == "" {
		return defaultConfig(), false
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return defaultConfig(), false
	}
	idx := bytes.Index(data, []byte(configMagic))
	if idx < 0 {
		return defaultConfig(), false
	}
	rest := data[idx+len(configMagic):]
	if n := bytes.IndexByte(rest, 0); n >= 0 {
		rest = rest[:n]
	}
	rest = bytes.TrimSpace(rest)
	cfg := defaultConfig()
	if err := json.Unmarshal(rest, &cfg); err != nil {
		return defaultConfig(), false
	}
	if cfg.Username == "" {
		cfg.Username = "tom"
	}
	return cfg, true
}

type InstallMsg struct {
	Progress float64
	Step     int
	StepName string
	Done     bool
	Err      error
}

var installStepNames = []string{
	"Preparing disk layout",
	"Writing Tom preview root and boot files",
	"Saving your settings",
	"Finishing the installation",
}

func runInstall(cfg Config, ch chan<- InstallMsg) {
	send := func(progress float64, step int, done bool, err error) {
		msg := InstallMsg{Progress: progress, Done: done, Err: err}
		if step >= 0 && step < len(installStepNames) {
			msg.Step = step
			msg.StepName = installStepNames[step]
		}
		ch <- msg
	}
	send(0.02, 0, false, nil)
	time.Sleep(250 * time.Millisecond)

	dev := cfg.Disk
	if dev == "" {
		dev = "/dev/vda"
	}
	totalSectors, err := diskSectors(dev)
	if err != nil {
		send(0, 0, true, err)
		return
	}
	f, err := os.OpenFile(dev, os.O_RDWR, 0)
	if err != nil {
		send(0, 0, true, err)
		return
	}
	defer f.Close()

	espSectors := uint64(espSize / 512)
	mbr, primary, entries, backup, err := makeGPT(totalSectors, espSectors)
	if err != nil {
		send(0, 0, true, err)
		return
	}
	if err := writeFullAt(f, mbr, 0); err != nil {
		send(0, 0, true, err)
		return
	}
	if err := writeFullAt(f, primary, 512); err != nil {
		send(0, 0, true, err)
		return
	}
	if err := writeFullAt(f, entries, 1024); err != nil {
		send(0, 0, true, err)
		return
	}
	if err := writeFullAt(f, entries, int64((totalSectors-33)*512)); err != nil {
		send(0, 0, true, err)
		return
	}
	if err := writeFullAt(f, backup, int64((totalSectors-1)*512)); err != nil {
		send(0, 0, true, err)
		return
	}
	send(0.14, 0, false, nil)
	time.Sleep(250 * time.Millisecond)

	payload, err := os.Open(payloadPath)
	if err != nil {
		send(0, 1, true, fmt.Errorf("preview install payload missing: %w", err))
		return
	}
	defer payload.Close()
	gz, err := gzip.NewReader(payload)
	if err != nil {
		send(0, 1, true, err)
		return
	}
	defer gz.Close()

	buf := make([]byte, 512*1024)
	written := int64(0)
	for {
		n, rerr := gz.Read(buf)
		if n > 0 {
			if written+int64(n) > espSize {
				send(0, 1, true, fmt.Errorf("install payload larger than reserved ESP space"))
				return
			}
			if err := writeFullAt(f, buf[:n], espOffset+written); err != nil {
				send(0, 1, true, err)
				return
			}
			written += int64(n)
			progress := 0.14 + 0.72*(float64(written)/float64(espSize))
			send(progress, 1, false, nil)
			time.Sleep(12 * time.Millisecond)
		}
		if rerr == io.EOF {
			break
		}
		if rerr != nil {
			send(0, 1, true, rerr)
			return
		}
	}
	if written != espSize {
		send(0, 1, true, fmt.Errorf("install payload size mismatch: got %d, want %d", written, espSize))
		return
	}
	send(0.88, 2, false, nil)
	time.Sleep(250 * time.Millisecond)

	if err := writeDiskConfig(f, cfg); err != nil {
		send(0, 2, true, err)
		return
	}
	send(0.94, 3, false, nil)
	time.Sleep(250 * time.Millisecond)
	if err := f.Sync(); err != nil {
		send(0, 3, true, err)
		return
	}
	send(0.98, 3, false, nil)
	time.Sleep(250 * time.Millisecond)
	send(1.0, 3, true, nil)
}
