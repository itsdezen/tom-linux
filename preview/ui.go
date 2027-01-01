package main

import (
	"fmt"
	"os"
	"strings"
	"syscall"
	"time"
)

type Hitbox struct {
	ID     string
	X, Y   int
	W, H   int
	Action func()
}

type App struct {
	scr  *Screen
	logo *Logo

	mode       string
	configPath string
	cfg        Config
	installed  Config
	hasConfig  bool

	screen            string
	started           time.Time
	splashTill        time.Time
	splashReadyLogged bool
	focusID           string

	focusables []string
	hitboxes   []Hitbox
	dirty      bool
	curX, curY int

	langIdx  int
	kbIdx    int
	superIdx int
	tzIdx    int
	testText string

	disks   []DiskInfo
	diskIdx int
	diskAck bool

	username  string
	password  string
	confirm   string
	accountEr string

	encOn bool

	installCh    chan InstallMsg
	progress     float64
	progStep     int
	progErr      string
	installBusy  bool
	installRunID int
}

var (
	languages = []string{
		"English (United States)",
		"English (United Kingdom)",
		"Vietnamese",
		"German",
		"French",
	}
	keyboards = []string{
		"US English",
		"UK English",
		"German (QWERTZ)",
		"French (AZERTY)",
		"Vietnamese (Telex)",
	}
	superKeys = []string{
		"Win / Command-like key",
		"Alt key",
	}
	timezones = []string{
		"UTC",
		"Asia/Ho_Chi_Minh",
		"Europe/Berlin",
		"America/New_York",
		"America/Los_Angeles",
	}
)

func newApp(scr *Screen, logo *Logo, mode, configPath string) *App {
	app := &App{
		scr:       scr,
		logo:      logo,
		mode:      mode,
		cfg:       defaultConfig(),
		screen:    "splash",
		started:   time.Now(),
		curX:      scr.W - 28,
		curY:      scr.H - 28,
		encOn:     true,
		installCh: make(chan InstallMsg, 128),
		dirty:     true,
	}
	if mode == "installed" {
		app.configPath = configPath
		cfg, ok := loadConfigFile(configPath)
		app.cfg = cfg
		app.installed = cfg
		app.hasConfig = ok
		app.username = cfg.Username
		app.splashTill = time.Now().Add(2800 * time.Millisecond)
	} else {
		app.splashTill = time.Now().Add(4200 * time.Millisecond)
		app.disks = detectDisks()
	}
	return app
}

func serialLog(msg string) {
	line := "TOM_PREVIEW: " + msg + "\n"
	f, err := os.OpenFile("/dev/ttyAMA0", os.O_WRONLY|os.O_APPEND, 0)
	if err == nil {
		_, _ = f.WriteString(line)
		_ = f.Close()
		return
	}
	fmt.Print(line)
}

func (app *App) start() {
	serialLog("screen=splash mode=" + app.mode)
}

func (app *App) tick() bool {
	if app.screen == "splash" && time.Now().After(app.splashTill) {
		app.advanceSplash()
		return true
	}
	if app.screen == "progress" || app.screen == "splash" {
		return true
	}
	return app.dirty
}

func (app *App) advanceSplash() {
	if app.mode == "installed" {
		app.transition("installed", "")
		return
	}
	app.transition("language", "next")
}

func (app *App) transition(screen, focus string) {
	app.screen = screen
	app.focusID = focus
	app.dirty = true
	app.serialScreen()
}

func (app *App) serialScreen() {
	switch app.screen {
	case "language", "keyboard", "timezone", "network", "disk", "account", "encryption":
		serialLog("screen=" + app.screen)
	case "progress":
		serialLog("screen=progress")
	case "complete":
		serialLog("screen=complete")
	case "installed":
		serialLog("screen=installed user=" + app.installed.Username)
	}
}

func (app *App) drawIfDirty() {
	if app.dirty || app.screen == "progress" || app.screen == "splash" {
		app.draw()
	}
}

func (app *App) draw() {
	app.focusables = nil
	app.hitboxes = nil
	switch app.screen {
	case "splash":
		app.drawSplash()
	case "language":
		app.drawLanguage()
	case "keyboard":
		app.drawKeyboard()
	case "timezone":
		app.drawTimezone()
	case "network":
		app.drawNetwork()
	case "disk":
		app.drawDisk()
	case "account":
		app.drawAccount()
	case "encryption":
		app.drawEncryption()
	case "progress":
		app.drawProgress()
	case "complete":
		app.drawComplete()
	case "installed":
		app.drawInstalled()
	}
	app.drawCursor()
	app.scr.Present()
	if app.screen == "splash" && !app.splashReadyLogged {
		app.splashReadyLogged = true
		serialLog("splash ready")
	}
	app.dirty = false
}

func (app *App) addHit(id string, x, y, w, h int, action func()) {
	app.hitboxes = append(app.hitboxes, Hitbox{ID: id, X: x, Y: y, W: w, H: h, Action: action})
}

func (app *App) addFocus(id string) {
	for _, f := range app.focusables {
		if f == id {
			return
		}
	}
	app.focusables = append(app.focusables, id)
}

func (app *App) focusNext(dir int) {
	if len(app.focusables) == 0 {
		return
	}
	idx := -1
	for i, f := range app.focusables {
		if f == app.focusID {
			idx = i
			break
		}
	}
	if idx < 0 {
		idx = 0
	} else {
		idx = (idx + dir + len(app.focusables)) % len(app.focusables)
	}
	app.focusID = app.focusables[idx]
	app.dirty = true
}

func (app *App) margin() int {
	m := app.scr.W / 16
	if m < 40 {
		m = 40
	}
	return m
}

func (app *App) drawCursor() {
	x, y := app.curX, app.curY
	shape := []string{
		"#...",
		"##..",
		"###.",
		"####",
		"###.",
		"#.#.",
		"#..#",
	}
	for dy, row := range shape {
		for dx := 0; dx < len(row); dx++ {
			if row[dx] == '#' {
				app.scr.fillRect(x+dx*2, y+dy*2, 2, 2, colInk)
				app.scr.setPixel(x+dx*2+1, y+dy*2+1, colWhite)
			}
		}
	}
}

func (app *App) drawHeader(title, subtitle string, step, total int) {
	s := app.scr
	s.fillRect(0, 0, s.W, s.H, colPaper)
	m := app.margin()
	s.drawLogo(app.logo, m, 24, 46, colInk)
	s.text(m+56, 34, "tom", colInk, 4)
	s.textRight(s.W-m, 28, "Tom Preview", colMuted, 3)
	if step > 0 {
		s.textRight(s.W-m, 56, fmt.Sprintf("Step %d of %d", step, total), colAccent, 2)
	}
	s.text(m, 112, title, colInk, 5)
	if subtitle != "" {
		s.text(m, 160, subtitle, colMuted, 3)
	}
	s.fillRect(m, 194, s.W-2*m, 2, colBorder)
}

func (app *App) buttonWidth(label string) int {
	w := textWidth(label, 3) + 72
	if w < 180 {
		w = 180
	}
	return w
}

func (app *App) drawButton(id string, x, y, w, h int, label string, primary, disabled, focusable bool, action func()) {
	s := app.scr
	if focusable {
		app.addFocus(id)
	}
	isFocus := focusable && app.focusID == id
	if isFocus {
		s.fillRoundRect(x-3, y-3, w+6, h+6, (h+6)/2, colAccent)
	}
	bg := colCard
	fg := colInk
	if primary {
		bg = colAccent
		fg = colWhite
	}
	if disabled {
		bg = Color{214, 209, 198}
		fg = Color{130, 125, 116}
	}
	s.fillRoundRect(x, y, w, h, h/2, bg)
	if !primary && !disabled {
		s.fillRoundRect(x, y, w, 2, 2, colBorder)
	}
	s.textCentered(x+w/2, y+(h-21)/2, label, fg, 3)
	if !disabled && action != nil {
		act := action
		app.addHit(id, x, y, w, h, func() {
			if focusable {
				app.focusID = id
			}
			act()
			app.dirty = true
		})
	}
}

func (app *App) drawFooter(nextLabel string, nextAction func(), nextDisabled bool, backAction func()) {
	s := app.scr
	m := app.margin()
	h := 56
	y := s.H - 44 - h
	nw := app.buttonWidth(nextLabel)
	nx := s.W - m - nw
	if nextDisabled {
		app.drawButton("next", nx, y, nw, h, nextLabel, true, true, false, nil)
	} else {
		app.drawButton("next", nx, y, nw, h, nextLabel, true, false, true, nextAction)
	}
	if backAction != nil {
		app.drawButton("back", m, y, 160, h, "Back", false, false, true, backAction)
	}
	s.text(m, s.H-26, "Click or Up/Down to choose  |  Tab to move  |  Enter/Space to activate  |  Close window or Ctrl+C to exit VM", colMuted, 1)
}

func (app *App) optionRow(id string, x, y, w, h int, label string, selected bool, action func()) {
	s := app.scr
	bg := colCard
	border := colBorder
	if selected {
		bg = colAccentBg
		border = colAccent
	}
	s.fillRoundRect(x, y, w, h, 14, border)
	s.fillRoundRect(x+2, y+2, w-4, h-4, 12, bg)
	cx := x + 24
	cy := y + h/2
	s.fillRoundRect(cx, cy-10, 20, 20, 10, border)
	if selected {
		s.fillRoundRect(cx+5, cy-5, 10, 10, 5, colAccent)
	} else {
		s.fillRoundRect(cx+4, cy-6, 12, 12, 6, colCard)
	}
	s.text(x+64, y+(h-21)/2, label, colInk, 3)
	act := action
	app.addHit(id, x, y, w, h, func() {
		if act != nil {
			act()
		}
		app.dirty = true
	})
}

func (app *App) checkboxRow(id string, x, y int, label string, checked bool, toggle func()) {
	s := app.scr
	app.addFocus(id)
	isFocus := app.focusID == id
	size := 30
	if isFocus {
		s.fillRoundRect(x-4, y-4, size+8, size+8, 10, colAccent)
	}
	box := colCard
	border := colBorder
	if checked {
		box = colAccent
		border = colAccent
	}
	s.fillRoundRect(x, y, size, size, 7, border)
	s.fillRoundRect(x+2, y+2, size-4, size-4, 5, box)
	if checked {
		s.fillRect(x+8, y+14, 6, 6, colWhite)
		s.fillRect(x+12, y+10, 6, 6, colWhite)
		s.fillRect(x+17, y+6, 6, 6, colWhite)
	}
	s.text(x+size+16, y+(size-21)/2, label, colInk, 3)
	app.addHit(id, x, y, size+16+textWidth(label, 3), size, func() {
		app.focusID = id
		toggle()
		app.dirty = true
	})
}

func (app *App) drawSplash() {
	s := app.scr
	s.fillRect(0, 0, s.W, s.H, colDark)
	cx := s.W / 2
	logoSize := s.H / 3
	if logoSize > 280 {
		logoSize = 280
	}
	s.drawLogo(app.logo, cx-logoSize/2, s.H/2-logoSize-70, logoSize, colCream)
	s.textCentered(cx, s.H/2+15, "tom", colCream, 12)
	s.textCentered(cx, s.H/2+110, "A Linux-based OS - Preview", Color{214, 205, 187}, 3)
	status := "Starting the Tom installer..."
	if app.mode == "installed" {
		status = "Starting your installed Tom Preview..."
	}
	s.textCentered(cx, s.H-70, status, Color{145, 158, 170}, 2)
}

func (app *App) drawLanguage() {
	app.drawHeader("Welcome to Tom", "Choose your language. You can change it later in Settings.", 1, 7)
	app.drawLanguageList()
	app.drawFooter("Continue", func() {
		app.cfg.Language = languages[app.langIdx]
		app.transition("keyboard", "next")
	}, false, func() { app.transition("language", "next") })
}

func (app *App) drawLanguageList() {
	s := app.scr
	m := app.margin()
	x, y, w := m, 226, s.W-2*m
	for i, lang := range languages {
		idx := i
		app.optionRow(fmt.Sprintf("opt:lang:%d", i), x, y+i*70, w, 58, lang, app.langIdx == idx, func() {
			app.langIdx = idx
		})
		_ = y
	}
}

func (app *App) drawKeyboard() {
	app.drawHeader("Keyboard", "Pick a layout and where the Super (Command-like) key sits.", 2, 7)
	s := app.scr
	m := app.margin()
	y := 208
	s.text(m, y, "Layout", colMuted, 2)
	y += 22
	for i, kb := range keyboards {
		idx := i
		app.optionRow(fmt.Sprintf("opt:kb:%d", i), m, y+i*50, s.W-2*m, 44, kb, app.kbIdx == idx, func() {
			app.kbIdx = idx
		})
	}
	y += len(keyboards)*50 + 10
	s.text(m, y, "Super key position", colMuted, 2)
	y += 22
	half := (s.W - 2*m - 20) / 2
	for i, sk := range superKeys {
		idx := i
		x := m + i*(half+20)
		app.optionRow(fmt.Sprintf("opt:super:%d", i), x, y, half, 44, sk, app.superIdx == idx, func() {
			app.superIdx = idx
		})
	}
	y += 58
	s.text(m, y, "Try typing (not required)", colMuted, 2)
	y += 20
	s.fillRoundRect(m, y, s.W-2*m, 42, 12, colBorder)
	s.fillRoundRect(m+2, y+2, s.W-2*m-4, 38, 10, colCard)
	shown := app.testText
	if shown == "" {
		shown = "Type here to test your keyboard layout..."
		s.text(m+20, y+10, shown, colMuted, 3)
	} else {
		s.text(m+20, y+10, shown, colInk, 3)
	}
	app.drawFooter("Continue", func() {
		app.cfg.Keyboard = keyboards[app.kbIdx]
		app.cfg.Super = superKeys[app.superIdx]
		app.transition("timezone", "next")
	}, false, func() { app.transition("language", "next") })
}

func (app *App) drawTimezone() {
	app.drawHeader("Time zone", "Choose your local time zone for the clock and logs.", 3, 7)
	s := app.scr
	m := app.margin()
	for i, tz := range timezones {
		idx := i
		app.optionRow(fmt.Sprintf("opt:tz:%d", i), m, 226+i*70, s.W-2*m, 58, tz, app.tzIdx == idx, func() {
			app.tzIdx = idx
		})
	}
	app.drawFooter("Continue", func() {
		app.cfg.Timezone = timezones[app.tzIdx]
		app.transition("network", "next")
	}, false, func() { app.transition("keyboard", "next") })
}

func (app *App) drawNetwork() {
	app.drawHeader("Network", "Wi-Fi is optional. This preview runs offline from its installation media.", 4, 7)
	s := app.scr
	m := app.margin()
	s.fillRoundRect(m, 230, s.W-2*m, 170, 16, colBorder)
	s.fillRoundRect(m+2, 232, s.W-2*m-4, 166, 14, colCard)
	s.text(m+30, 258, "Offline installation", colInk, 4)
	s.paragraph(m+30, 310, s.W-2*m-60,
		"No network adapter is configured in this trial VM. You can skip Wi-Fi now; the installer carries everything it needs, and you can connect in Settings after installing.",
		colMuted, 3)
	s.fillRoundRect(m, 440, s.W-2*m, 86, 14, colGreenBg)
	s.text(m+30, 466, "Wi-Fi / network: Skip for now (offline)", colInk, 3)
	app.drawFooter("Continue offline", func() {
		app.cfg.Network = "Offline (skipped)"
		app.transition("disk", "ack")
	}, false, func() { app.transition("timezone", "next") })
}

func (app *App) drawDisk() {
	app.drawHeader("Choose a disk", "Select where Tom Preview will be installed.", 5, 7)
	s := app.scr
	m := app.margin()
	s.text(m, 216, "Available disks", colMuted, 2)
	for i, disk := range app.disks {
		idx := i
		label := fmt.Sprintf("%s  -  %s", disk.Name, disk.Size)
		app.optionRow(fmt.Sprintf("opt:disk:%d", i), m, 246+i*62, s.W-2*m, 54, label, app.diskIdx == idx, func() {
			app.diskIdx = idx
		})
	}
	wy := 246 + len(app.disks)*62 + 24
	s.fillRoundRect(m, wy, s.W-2*m, 150, 16, colRed)
	s.fillRoundRect(m+2, wy+2, s.W-2*m-4, 146, 14, colRedBg)
	s.text(m+28, wy+20, "Warning: this erases the selected disk", colRed, 4)
	selected := "/dev/vda"
	if app.diskIdx < len(app.disks) {
		selected = app.disks[app.diskIdx].Name
	}
	s.paragraph(m+28, wy+64, s.W-2*m-56,
		fmt.Sprintf("Everything on %s will be permanently erased and replaced with Tom Preview. Existing systems on this disk will not be kept. Nothing is changed until you press Install.", selected),
		colInk, 2)
	app.checkboxRow("ack", m, wy+180, "I understand all data on this disk will be erased", app.diskAck, func() {
		app.diskAck = !app.diskAck
	})
	app.drawFooter("Continue", func() {
		if !app.diskAck {
			return
		}
		if len(app.disks) > 0 {
			app.cfg.Disk = app.disks[app.diskIdx].Name
		}
		app.transition("account", "field:username")
	}, !app.diskAck, func() { app.transition("network", "next") })
}

func (app *App) drawTextField(id, label, value string, masked bool, y int) {
	s := app.scr
	m := app.margin()
	x, w := m, s.W-2*m
	app.addFocus(id)
	isFocus := app.focusID == id
	s.text(x, y, label, colInk, 3)
	boxY := y + 30
	border := colBorder
	if isFocus {
		border = colAccent
	}
	s.fillRoundRect(x, boxY, w, 58, 12, border)
	s.fillRoundRect(x+2, boxY+2, w-4, 54, 10, colCard)
	shown := value
	if masked {
		shown = strings.Repeat("*", len([]rune(value)))
	}
	if shown == "" {
		s.text(x+20, boxY+17, "Click or use Tab to type...", colMuted, 3)
	} else {
		s.text(x+20, boxY+17, shown, colInk, 3)
	}
	if isFocus {
		cx := x + 20 + textWidth(shown, 3) + 4
		if cx < x+w-10 {
			s.fillRect(cx, boxY+12, 3, 34, colAccent)
		}
	}
	fieldID := id
	app.addHit(id, x, boxY, w, 58, func() {
		app.focusID = fieldID
		app.dirty = true
	})
}

func (app *App) drawAccount() {
	app.drawHeader("Your account", "Create the user account for Tom Preview. This stays on this machine.", 6, 7)
	s := app.scr
	m := app.margin()
	app.drawTextField("field:username", "Username", app.username, false, 214)
	app.drawTextField("field:password", "Password", app.password, true, 324)
	app.drawTextField("field:confirm", "Confirm password", app.confirm, true, 434)
	if app.accountEr != "" {
		s.text(m, 562, app.accountEr, colRed, 3)
	} else {
		s.text(m, 562, "Tip: username uses lowercase letters, numbers, '-' or '_'; password at least 4 characters.", colMuted, 2)
	}
	app.drawFooter("Continue", func() { app.accountNext() }, false, func() {
		app.transition("disk", "ack")
	})
}

func validUsername(u string) bool {
	if u == "" || len(u) > 32 {
		return false
	}
	for i, r := range u {
		if r >= 'a' && r <= 'z' || r >= '0' && r <= '9' {
			continue
		}
		if i > 0 && (r == '-' || r == '_') {
			continue
		}
		return false
	}
	return true
}

func (app *App) accountNext() {
	user := strings.TrimSpace(app.username)
	if !validUsername(user) {
		app.accountEr = "Username must start with a lowercase letter or digit and use only letters, numbers, '-' or '_'."
		app.dirty = true
		return
	}
	if len([]rune(app.password)) < 4 {
		app.accountEr = "Password must be at least 4 characters."
		app.dirty = true
		return
	}
	if app.password != app.confirm {
		app.accountEr = "Passwords do not match. Try again."
		app.dirty = true
		return
	}
	app.accountEr = ""
	app.cfg.Username = user
	app.transition("encryption", "enc_toggle")
}

func (app *App) drawEncryption() {
	app.drawHeader("Encryption and install", "Review your choices, then install Tom Preview.", 7, 7)
	s := app.scr
	m := app.margin()
	ey := 218
	app.checkboxRow("enc_toggle", m, ey, "Encrypt this disk (recommended)", app.encOn, func() {
		app.encOn = !app.encOn
	})
	state := "Off"
	if app.encOn {
		state = "On"
	}
	s.paragraph(m, ey+64, s.W-2*m,
		"Encryption protects your files if the computer is lost. In this Preview, the choice is recorded; full LUKS2 disk encryption arrives with the Arch-based root in M3. Current setting: "+state+".",
		colMuted, 2)
	// Summary card
	sy := 352
	s.fillRoundRect(m, sy, s.W-2*m, 250, 16, colBorder)
	s.fillRoundRect(m+2, sy+2, s.W-2*m-4, 246, 14, colCard)
	s.text(m+28, sy+22, "Install summary", colInk, 4)
	rows := []string{
		"Language: " + app.cfg.Language,
		"Keyboard: " + app.cfg.Keyboard + " / Super: " + app.cfg.Super,
		"Time zone: " + app.cfg.Timezone,
		"Network: Offline (skipped)",
		"Disk: " + app.cfg.Disk + " (all data will be erased)",
		"User: " + app.cfg.Username,
		"Encryption: " + state + " (preview best effort)",
	}
	for i, row := range rows {
		s.text(m+28, sy+72+i*24, row, colInk, 2)
	}
	app.drawFooter("Install Tom Preview", func() {
		app.cfg.Encryption = app.encOn
		if app.cfg.Username == "" {
			app.cfg.Username = strings.TrimSpace(app.username)
		}
		app.startInstall()
	}, false, func() { app.transition("account", "next") })
}

func (app *App) startInstall() {
	if app.installBusy {
		return
	}
	app.installBusy = true
	app.installRunID++
	runID := app.installRunID
	app.progress = 0
	app.progStep = 0
	app.progErr = ""
	app.screen = "progress"
	app.focusID = ""
	app.dirty = true
	serialLog("screen=progress")
	serialLog("install starting disk=" + app.cfg.Disk)
	cfg := app.cfg
	go func() {
		runInstall(cfg, app.installCh)
		_ = runID
	}()
}

func (app *App) handleInstallMsg(msg InstallMsg) {
	if msg.Err != nil {
		app.installBusy = false
		app.progErr = msg.Err.Error()
		app.dirty = true
		serialLog("install error: " + msg.Err.Error())
		return
	}
	app.progress = msg.Progress
	app.progStep = msg.Step
	app.dirty = true
	if msg.Done {
		app.installBusy = false
		app.installCh = make(chan InstallMsg, 128)
		app.transition("complete", "reboot")
		serialLog("install complete")
	}
}

func (app *App) drawProgress() {
	s := app.scr
	s.fillRect(0, 0, s.W, s.H, colPaper)
	m := app.margin()
	s.drawLogo(app.logo, m, 24, 46, colInk)
	s.text(m+56, 34, "tom", colInk, 4)
	s.textRight(s.W-m, 30, "Tom Preview installer", colMuted, 3)
	s.text(m, 120, "Installing Tom Preview", colInk, 5)
	s.text(m, 168, "Please wait. Do not close the VM window while files are being written.", colMuted, 2)

	barY := 240
	barW := s.W - 2*m
	s.fillRoundRect(m, barY, barW, 26, 13, colBorder)
	innerW := int(float64(barW-4) * app.progress)
	if innerW > 0 {
		s.fillRoundRect(m+2, barY+2, innerW, 22, 11, colAccent)
	}
	s.text(m, barY+42, fmt.Sprintf("%d%%", int(app.progress*100)), colInk, 3)

	for i, step := range installStepNames {
		y := 360 + i*58
		if i < app.progStep || (i == app.progStep && app.progress >= 1.0) {
			s.fillRoundRect(m, y, 34, 34, 17, colGreen)
			s.text(m+11, y+8, "v", colWhite, 2)
		} else if i == app.progStep && app.progErr == "" {
			s.fillRoundRect(m, y, 34, 34, 17, colAccent)
			s.text(m+11, y+8, ">", colWhite, 2)
		} else {
			s.fillRoundRect(m, y, 34, 34, 17, colBorder)
		}
		color := colMuted
		if i <= app.progStep {
			color = colInk
		}
		s.text(m+54, y+6, step, color, 3)
	}
	if app.progErr != "" {
		s.fillRoundRect(m, 620, s.W-2*m, 64, 12, colRed)
		s.fillRoundRect(m+2, 622, s.W-2*m-4, 60, 10, colRedBg)
		s.paragraph(m+20, 636, s.W-2*m-40, "Install failed: "+app.progErr, colRed, 2)
		app.drawButton("retry", s.W-m-app.buttonWidth("Retry install"), s.H-100, app.buttonWidth("Retry install"), 52, "Retry install", true, false, true, func() {
			app.startInstall()
		})
	} else {
		s.text(m, s.H-70, "Tip: the installed preview boots from the disk automatically after reboot.", colMuted, 2)
	}
}

func (app *App) drawComplete() {
	s := app.scr
	s.fillRect(0, 0, s.W, s.H, colPaper)
	m := app.margin()
	s.drawLogo(app.logo, m, 24, 46, colInk)
	s.text(m+56, 34, "tom", colInk, 4)
	s.textRight(s.W-m, 30, "Tom Preview", colMuted, 3)
	cx := s.W / 2
	s.fillRoundRect(cx-66, 130, 132, 132, 66, colGreenBg)
	s.fillRoundRect(cx-50, 146, 100, 100, 50, colGreen)
	s.textCentered(cx, 178, "ok", colWhite, 5)
	s.textCentered(cx, 292, "Tom Preview is installed", colInk, 6)
	s.textCentered(cx, 354, "Your new preview root is ready on "+app.cfg.Disk+".", colMuted, 3)
	cardW := s.W - 2*m - 260
	if cardW < 600 {
		cardW = s.W - 2*m
	}
	cardX := (s.W - cardW) / 2
	s.fillRoundRect(cardX, 408, cardW, 186, 16, colBorder)
	s.fillRoundRect(cardX+2, 410, cardW-4, 182, 14, colCard)
	rows := []string{
		"User: " + app.cfg.Username + "    Language: " + app.cfg.Language,
		"Keyboard: " + app.cfg.Keyboard + " / Super: " + app.cfg.Super,
		"Time zone: " + app.cfg.Timezone,
		"Disk: " + app.cfg.Disk + "    Encryption: " + map[bool]string{true: "on", false: "off"}[app.cfg.Encryption],
	}
	for i, r := range rows {
		s.text(cardX+28, 436+i*32, r, colInk, 2)
	}
	s.textCentered(cx, 620, "Press Enter or click Reboot to boot the installed Tom Preview.", colMuted, 2)
	reboot := func() {
		serialLog("reboot requested")
		syscall.Sync()
		os.Exit(42)
	}
	bw := app.buttonWidth("Reboot into Tom")
	bw2 := app.buttonWidth("Power off")
	total := bw + 24 + bw2
	x := (s.W - total) / 2
	y := s.H - 108
	app.drawButton("reboot", x, y, bw, 56, "Reboot into Tom", true, false, true, reboot)
	app.drawButton("poweroff", x+bw+24, y, bw2, 56, "Power off", false, false, true, func() {
		serialLog("poweroff requested")
		syscall.Sync()
		os.Exit(43)
	})
}

func (app *App) drawInstalled() {
	s := app.scr
	cfg := app.installed
	s.fillRect(0, 0, s.W, s.H, colDark)
	// top panel
	s.fillRect(0, 0, s.W, 52, colDark2)
	m := app.margin()
	s.drawLogo(app.logo, m, 10, 30, colCream)
	s.text(m+42, 17, "tom", colCream, 4)
	s.textCentered(s.W/2, 18, "Tom Preview", Color{180, 190, 200}, 3)
	s.textRight(s.W-m, 18, "installed", colAccent, 3)
	// subtle desktop pattern
	for i := 0; i < 12; i++ {
		s.fillRoundRect(m+i*90, s.H-250-((i*37)%90), 64, 64, 18, Color{22, 34, 46})
	}
	// welcome window
	cx := s.W / 2
	ww := s.W - 2*m - 120
	if ww < 700 {
		ww = s.W - 2*m
	}
	wh := 360
	wx := cx - ww/2
	wy := 150
	s.fillRoundRect(wx-4, wy-4, ww+8, wh+8, 20, Color{32, 48, 62})
	s.fillRoundRect(wx, wy, ww, wh, 16, colCream)
	s.fillRect(wx, wy+44, ww, 2, colBorder)
	s.drawLogo(app.logo, wx+24, wy+10, 26, colInk)
	s.text(wx+58, wy+15, "Welcome to Tom", colInk, 3)
	// window dots (functional window decoration)
	s.fillRoundRect(wx+ww-86, wy+18, 12, 12, 6, Color{239, 68, 68})
	s.fillRoundRect(wx+ww-66, wy+18, 12, 12, 6, Color{234, 179, 8})
	s.fillRoundRect(wx+ww-46, wy+18, 12, 12, 6, Color{34, 197, 94})
	user := cfg.Username
	if user == "" {
		user = "tom"
	}
	s.text(wx+32, wy+76, "Hello, "+user+"!", colInk, 6)
	s.paragraph(wx+32, wy+132, ww-64,
		"Tom Preview is installed and running from your disk. This early preview has the framebuffer shell; the full Arch-based desktop, Hyprland, Quickshell and catalog arrive in M3.",
		colMuted, 2)
	rows := []string{
		"Language: " + cfg.Language + "    Keyboard: " + cfg.Keyboard,
		"Super: " + cfg.Super + "    Time zone: " + cfg.Timezone,
		"Disk: " + cfg.Disk + "    Encryption: " + map[bool]string{true: "on (preview)", false: "off"}[cfg.Encryption],
		"Console shell: serial port ttyAMA0",
	}
	for i, r := range rows {
		s.text(wx+32, wy+246+i*26, r, colInk, 2)
	}
	// status / hint
	s.textCentered(cx, s.H-84, "Tab to select  |  Enter to activate  |  Close the VM window to stop", Color{180, 190, 200}, 2)
	reboot := func() {
		serialLog("reboot requested")
		syscall.Sync()
		os.Exit(42)
	}
	poweroff := func() {
		serialLog("poweroff requested")
		syscall.Sync()
		os.Exit(43)
	}
	bw := app.buttonWidth("Reboot")
	bw2 := app.buttonWidth("Power off")
	x := cx - (bw+bw2+24)/2
	y := s.H - 160
	app.drawButton("reboot", x, y, bw, 52, "Reboot", true, false, true, reboot)
	app.drawButton("poweroff", x+bw+24, y, bw2, 52, "Power off", false, false, true, poweroff)
}

func (app *App) handleClick(x, y int) {
	for i := len(app.hitboxes) - 1; i >= 0; i-- {
		h := app.hitboxes[i]
		if x >= h.X && x < h.X+h.W && y >= h.Y && y < h.Y+h.H {
			h.Action()
			return
		}
	}
}

func (app *App) activateFocused() {
	if app.focusID == "" {
		return
	}
	for i := len(app.hitboxes) - 1; i >= 0; i-- {
		if app.hitboxes[i].ID == app.focusID {
			app.hitboxes[i].Action()
			return
		}
	}
}

func (app *App) cycleOption(delta int, length int, idx *int) {
	if length <= 0 {
		return
	}
	*idx = (*idx + delta + length) % length
	app.dirty = true
}

func (app *App) appendField(field, value string, r rune) string {
	if r == 0 {
		return value
	}
	if len([]rune(value)) >= 64 {
		return value
	}
	return value + string(r)
}

func (app *App) handleKey(name string, r rune) {
	if app.screen == "splash" {
		if name == "enter" || name == "space" || name == "esc" {
			app.advanceSplash()
		}
		return
	}
	if app.screen == "installed" {
		switch name {
		case "tab":
			app.focusNext(1)
		case "enter", "space":
			app.activateFocused()
		}
		return
	}
	if app.screen == "progress" {
		if app.progErr != "" {
			if name == "enter" {
				app.activateFocused()
			} else if name == "tab" {
				app.focusNext(1)
			}
		}
		return
	}
	if app.screen == "complete" {
		switch name {
		case "tab":
			app.focusNext(1)
		case "left", "right", "up", "down":
			app.focusNext(1)
		case "enter", "space":
			app.activateFocused()
		}
		return
	}

	// account text fields
	if app.screen == "account" && strings.HasPrefix(app.focusID, "field:") {
		field := strings.TrimPrefix(app.focusID, "field:")
		switch name {
		case "tab":
			app.focusNext(1)
			return
		case "enter":
			app.focusNext(1)
			return
		case "backspace":
			switch field {
			case "username":
				app.username = trimLastRune(app.username)
			case "password":
				app.password = trimLastRune(app.password)
			case "confirm":
				app.confirm = trimLastRune(app.confirm)
			}
			app.accountEr = ""
			app.dirty = true
			return
		case "space":
			r = ' '
		}
		if r == 0 {
			return
		}
		switch field {
		case "username":
			app.username = app.appendField(field, app.username, r)
		case "password":
			app.password = app.appendField(field, app.password, r)
		case "confirm":
			app.confirm = app.appendField(field, app.confirm, r)
		}
		app.accountEr = ""
		app.dirty = true
		return
	}

	// keyboard screen accepts typed test text
	if app.screen == "keyboard" && r != 0 {
		if name == "space" {
			r = ' '
		}
		if len([]rune(app.testText)) < 48 {
			app.testText += string(r)
		}
		app.dirty = true
		return
	}

	switch name {
	case "tab":
		app.focusNext(1)
	case "up":
		app.handleVertical(-1)
	case "down":
		app.handleVertical(1)
	case "left":
		app.handleHorizontal(-1)
	case "right":
		app.handleHorizontal(1)
	case "enter", "space":
		app.activateFocused()
	}
}

func trimLastRune(s string) string {
	r := []rune(s)
	if len(r) == 0 {
		return s
	}
	return string(r[:len(r)-1])
}

func (app *App) handleVertical(delta int) {
	switch app.screen {
	case "language":
		app.cycleOption(delta, len(languages), &app.langIdx)
	case "keyboard":
		app.cycleOption(delta, len(keyboards), &app.kbIdx)
	case "timezone":
		app.cycleOption(delta, len(timezones), &app.tzIdx)
	case "disk":
		app.cycleOption(delta, len(app.disks), &app.diskIdx)
	case "encryption":
		app.focusNext(1)
	default:
		app.focusNext(1)
	}
}

func (app *App) handleHorizontal(delta int) {
	switch app.screen {
	case "keyboard":
		app.cycleOption(delta, len(superKeys), &app.superIdx)
	case "encryption":
		app.encOn = !app.encOn
		app.dirty = true
	case "language":
		app.cycleOption(delta, len(languages), &app.langIdx)
	case "timezone":
		app.cycleOption(delta, len(timezones), &app.tzIdx)
	case "disk":
		app.cycleOption(delta, len(app.disks), &app.diskIdx)
	default:
		app.focusNext(delta)
	}
}
