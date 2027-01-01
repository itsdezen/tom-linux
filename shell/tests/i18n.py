"""The shell's languages against stubs, with the real `tom` and real files;
see harness.py. Starts in English (no language.conf), switches to Vietnamese
from the Settings language page, checks the live switch across the Settings,
menu, Welcome, Help, Install Software and shortcut sheet surfaces, then edits
the plain file by hand to prove English fallback and the live switch back.

Usage: i18n.py <repository> <temporary directory> [<screenshot directory>]
"""

import json

from PySide6.QtTest import QTest

import harness
from harness import HOME, check, finish, js, panels, shoot, tom, wait

CONFIG = HOME / ".config/tom"
LANGUAGE = CONFIG / "language.conf"


def shows(window, text):
    return harness.search(window, f"typeof item.text === 'string' && item.text.indexOf({json.dumps(text)}) >= 0", "true") is True


def window(title):
    return next((w for w in panels() if w.title() == title), None)


def any_window_shows(text):
    return any(shows(w, text) for w in panels())


def click(w, name):
    return harness.click(w, f"item.objectName === {json.dumps(name)}")


def idle():
    QTest.qWait(120)
    return wait(lambda: not js("settings.busy") and js("settings.reading !== null"), 20)


# --- English by default ---------------------------------------------------------
check(js("i18n.locale") == "en", "without language.conf the shell speaks English")
check(js("actions.leaves.find(i => i.id === 'session.lock').title") == "Lock", "the menu starts in English")
check(not LANGUAGE.exists(), "no language file exists at first")

js("settings.open('language')")
check(wait(lambda: window("Settings") is not None), "Settings opens its language page")
check(idle(), "settings are read")
check(js("settings.page") == "language", "the language page is open")
check(js("settings.view.settings.find(s => s.key === 'language.locale').value") == "en",
      "English is the default language setting")
shoot("i18n-settings-en")

# --- switch from the Settings selector ------------------------------------------
check(harness.pick(window("Settings"), "language.locale", "viet", "vi"), "the language selector has a Vietnamese choice")
check(wait(lambda: js("i18n.locale") == "vi"), "choosing Tiếng Việt switches the shell live")
check(wait(lambda: "thg" in (harness.search(next(w for w in panels() if harness.name(w) == "tom-bar"), "item.objectName === 'bar-clock'", "item.label") or "")),
      "and the clock writes its date in Vietnamese")
check(idle() and js("settings.data.settings.find(s => s.key === 'language.locale').value") == "vi",
      "the setting reads back as Vietnamese")
check(LANGUAGE.exists() and LANGUAGE.read_text().splitlines()[:1] == ["language = vi"],
      "the language is a plain line in ~/.config/tom/language.conf")
check("locale = vi_VN.UTF-8" not in LANGUAGE.read_text(), "the region is not changed just because the language is")
check(wait(lambda: window("Cài đặt") is not None), "the Settings window title changes at once")
settings = window("Cài đặt")
check(shows(settings, "Ngôn ngữ & khu vực") and shows(settings, "Ngôn ngữ"),
      "the page heading and setting title are Vietnamese")
check(shows(settings, "Bố cục bàn phím") and shows(settings, "Đặt ở trang Bàn phím."),
      "the page links are Vietnamese")
check(js("settings.view.pages.find(p => p.id === 'appearance').title") == "Giao diện",
      "the sidebar page names are Vietnamese")
check(js("settings.view.settings.find(s => s.key === 'appearance.mode').choices.map(c => c.label).join(',')") == "Sáng,Tối",
      "choice labels are Vietnamese")
check(shows(settings, "Tiếng Việt"), "the language choice keeps its own name")
shoot("i18n-settings-vi")

# --- the rest of the shell follows live -----------------------------------------
check(js("actions.leaves.find(i => i.id === 'session.lock').title") == "Khóa", "the system menu is Vietnamese")
check(js("actions.leaves.find(i => i.id === 'session.restart').confirm")
      == "Khởi động lại máy tính này? Công việc chưa lưu sẽ bị mất.", "menu confirmations are Vietnamese")
check(js("actions.leaves.find(a => a.id === 'settings.language').title") == "Cài đặt Ngôn ngữ & khu vực",
      "search offers the translated settings page")
check(js("actions.leaves.find(a => a.id === 'help.start').title") == "Trợ giúp: Bắt đầu",
      "search offers the translated help topic")
js("settings.close()")
QTest.qWait(50)

check(js("welcome.open()") == "hello", "the welcome opens for the check")
check(wait(lambda: window("Chào mừng đến với Tom") is not None), "the welcome title is Vietnamese")
welcome = window("Chào mừng đến với Tom")
check(shows(welcome, "Chào mừng đến với Tom") and shows(welcome, "Không cần tài khoản"),
      "the first step and its lines are Vietnamese")
check(shows(welcome, "Bắt đầu"), "the welcome button is Vietnamese")
js("welcome.next()")
QTest.qWait(100)
check(wait(lambda: shows(welcome, "Ngôn ngữ và khu vực")), "the region step is Vietnamese too")
check(harness.search(welcome, "item.objectName === 'language.locale'", "item.label + item.options.length") == "Tiếng Việt69",
      "the region step has the list of languages")
check(harness.search(welcome, "item.objectName === 'language.format'", "item.options.length") == 128, "and that of regions")
shoot("i18n-welcome-vi")
js("welcome.step = 'tour'")
QTest.qWait(300)
check(harness.cut(welcome) == [], f"the tour shows every Vietnamese name whole: {harness.cut(welcome)}")
js("welcome.close()")
QTest.qWait(50)

check(js("help.open('start')") == "start", "Help opens at the first topic")
check(wait(lambda: window("Trợ giúp") is not None), "the Help title is Vietnamese")
help_window = window("Trợ giúp")
check(harness.cut(help_window) == [], f"no name in it is cut: {harness.cut(help_window)}")
check(shows(help_window, "Bắt đầu") and shows(help_window, "Làm quen màn hình"),
      "the Help topic heading and summary are Vietnamese")
check(shows(help_window, "Nhấn") and any_window_shows("Nhận trợ giúp"), "the Help body and sidebar are Vietnamese")
shoot("i18n-help-vi")
js("help.open('manual')")
check(wait(lambda: shows(help_window, "viết bằng tiếng Anh")) and shows(help_window, "Hướng dẫn sử dụng"),
      "the manual is offered in Vietnamese and says that it is in English")
js("help.show('manual', 'what-tom-is')")
check(wait(lambda: shows(help_window, "Mục lục")) and shows(help_window, "Tiếp"), "its buttons are Vietnamese")
js("help.close()")
QTest.qWait(50)

js("catalog.open('')")
check(wait(lambda: window("Cài phần mềm") is not None), "Install Software is Vietnamese")
catalog_window = window("Cài phần mềm")
check(wait(lambda: shows(catalog_window, "Tất cả ứng dụng")), "the catalog sidebar is Vietnamese")
shoot("i18n-catalog-vi")
js("catalog.close()")
QTest.qWait(50)

js("surfaces.toggle('shortcuts')")
check(wait(lambda: js("shortcuts.groups.length") == 11), "the shortcut sheet reads the shortcuts")
QTest.qWait(80)
check(any_window_shows("Phím tắt") and any_window_shows("Trong ứng dụng") and any_window_shows("Sao chép"),
      "the shortcut sheet title, groups and actions are Vietnamese")
shoot("i18n-shortcuts-vi")
js("surfaces.close()")

check(js("i18n.t('shell.lock.wrong_password')") == "Sai mật khẩu.", "lock screen words are Vietnamese")
check(js("i18n.t('shell.lock.caps_lock')") == "Caps Lock đang bật", "lock screen hints are Vietnamese")

# --- no text is cut in Tom's windows, at the sizes a 1280 x 800 display gives them --------
def check_texts(language, settings_title, welcome_title):
    js("settings.open('appearance')")
    check(wait(lambda: window(settings_title) is not None) and idle(), f"{language}: Settings opens")
    window(settings_title).resize(1254, 640)
    for page in js("settings.registry.pages.map(p => p.id)"):
        js(f"settings.open('{page}')")
        QTest.qWait(120)
        lost = harness.cut(window(settings_title))
        check(lost == [], f"{language}: every text of {page} fits: {lost}")
    js("settings.close()")
    js("welcome.open()")
    check(wait(lambda: window(welcome_title) is not None), f"{language}: Welcome opens")
    window(welcome_title).resize(760, 632)
    for step in js("welcome.steps.map(s => s.id)"):
        js(f"welcome.step = '{step}'")
        QTest.qWait(120)
        lost = harness.cut(window(welcome_title))
        check(lost == [], f"{language}: every text of the {step} step fits: {lost}")
        shoot(f"i18n-{language}-welcome-{step}")
    js("welcome.close()")


check_texts("vi", "Cài đặt", "Chào mừng đến với Tom")

# --- plain-file edits switch live, and unknown values fall back to English ------
LANGUAGE.write_text("language = fr\n")
check(wait(lambda: js("i18n.locale") == "fr"), "a locale without a shell catalog still resolves")
check(js("actions.leaves.find(i => i.id === 'session.lock').title") == "Lock", "and its missing strings fall back to English")

LANGUAGE.write_text("# mine\nlanguage = vi  # Vietnamese\n")
check(wait(lambda: js("i18n.locale") == "vi"), "a hand edit of the plain file switches live too")
check(js("actions.leaves.find(i => i.id === 'session.lock').title") == "Khóa", "and the menu is Vietnamese again")

tom("settings", "set", "language.locale", "en")
check(wait(lambda: js("i18n.locale") == "en"), "tom settings set switches back to English")
check(js("actions.leaves.find(i => i.id === 'session.lock').title") == "Lock", "the menu follows the command")
check_texts("en", "Settings", "Welcome to Tom")

finish()
