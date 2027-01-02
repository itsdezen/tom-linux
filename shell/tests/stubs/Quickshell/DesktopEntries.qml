pragma Singleton
import QtQuick

// Entries as Quickshell reports them; tests/render.py writes matching files.
QtObject {
  function entry(id, name, category, extra) {
    return Object.assign({
      id: id, name: name, genericName: "", comment: "", icon: "", startupClass: "", noDisplay: false,
      runInTerminal: false, command: [id], workingDirectory: "", actions: [], keywords: [], categories: [category],
      mimeTypes: []
    }, extra || {})
  }
  readonly property EntryModel applications: EntryModel {
    values: [
      entry("files", "Files", "FileManager", { icon: "org.gnome.Nautilus", mimeTypes: ["inode/directory"] }),
      entry("tom-settings", "Settings", "Settings", { icon: "tom-settings", command: ["tom-settings"] }),
      entry("web", "Web Browser", "WebBrowser", { actions: [{ id: "private", name: "New Private Window", command: ["web", "--private"] }], mimeTypes: ["text/html", "x-scheme-handler/http", "x-scheme-handler/https"] }),
      entry("foot", "Foot", "TerminalEmulator", { icon: "foot", command: ["foot"] }),
       entry("test-term", "Test Term", "TerminalEmulator", { icon: "test-term", command: ["test-term"] }),
      entry("editor", "Text Editor", "Utility", { categories: ["Utility", "TextEditor"], mimeTypes: ["text/plain"] }),
      entry("firefox", "Firefox", "WebBrowser", { categories: ["Network", "WebBrowser"], mimeTypes: ["text/html", "application/xhtml+xml", "x-scheme-handler/http", "x-scheme-handler/https"] }),
      entry("test-browser", "Test Browser", "WebBrowser", { categories: ["Network", "WebBrowser"], mimeTypes: ["text/html", "application/xhtml+xml", "x-scheme-handler/http", "x-scheme-handler/https"] }),
      entry("org.gnome.TextEditor", "Text Editor", "TextEditor", { mimeTypes: ["text/plain"] }),
      entry("org.gnome.Nautilus", "Files", "FileManager", { mimeTypes: ["inode/directory"] }),
      entry("org.gnome.Loupe", "Image Viewer", "Graphics", { categories: ["Graphics", "Viewer", "RasterGraphics"], mimeTypes: ["image/png", "image/jpeg", "image/svg+xml"] }),
      entry("org.gnome.Papers", "Document Viewer", "Office", { categories: ["Office", "Viewer"], mimeTypes: ["application/pdf", "application/epub+zip"] }),
      entry("org.gnome.FileRoller", "Archive Manager", "Utility", { categories: ["Utility", "Archiving", "Compression"], mimeTypes: ["application/zip", "application/x-tar", "application/x-7z-compressed"] }),
      entry("vlc", "VLC", "AudioVideo", { categories: ["AudioVideo", "Player"], mimeTypes: ["audio/mpeg", "audio/flac", "video/mp4", "video/x-matroska"] }),
      entry("monitor", "System Monitor", "System", { runInTerminal: true }),
      entry("ghost", "Ghost App", "Utility")
    ]
  }
  function byId(id) { return applications.values.find(function(item) { return item.id === id }) || null }
}
