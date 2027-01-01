(async function () {
  const meta = document.getElementById("release-meta");
  const arch = document.getElementById("release-arch");
  const actions = document.getElementById("download-actions");
  const details = document.getElementById("download-details");
  const sha = document.getElementById("release-sha");
  const parts = document.getElementById("release-parts");
  try {
    const response = await fetch("releases.json", { cache: "no-store" });
    if (!response.ok) throw new Error("release metadata missing");
    const data = await response.json();
    const releases = Array.isArray(data.releases) ? data.releases : [];
    const release = releases.find((item) => item.arch === "x86_64");
    if (!release) throw new Error("no x86_64 release");
    const iso = release.iso || {};
    arch.textContent = release.arch;
    meta.textContent = `${release.version || ""} · ${release.label || "ISO"}${iso.size ? " · " + formatSize(iso.size) : ""}`.replace(/^ · /, "");
    actions.replaceChildren();
    if (iso.url) {
      const link = document.createElement("a");
      link.className = "button";
      link.href = iso.url;
      link.textContent = "Download ISO (x86_64)";
      link.setAttribute("download", "");
      actions.appendChild(link);
    } else if (release.page) {
      const link = document.createElement("a");
      link.className = "button";
      link.href = release.page;
      link.textContent = "Download ISO (x86_64)";
      link.rel = "noopener";
      actions.appendChild(link);
    }
    if (!iso.url && Array.isArray(iso.parts) && iso.parts.length > 1) {
      const second = document.createElement("a");
      second.className = "button secondary";
      second.href = iso.parts[1].url;
      second.textContent = "Download part 2";
      second.setAttribute("download", "");
      actions.appendChild(second);
    }
    if (iso.sha256) {
      sha.textContent = `SHA-256  ${iso.sha256}`;
      details.hidden = false;
      if (Array.isArray(iso.parts) && iso.parts.length > 1) {
        const p = document.createElement("p");
        p.className = "muted mono";
        p.textContent = "Mirror parts on GitHub: " + iso.parts.map((part, index) => `part ${index + 1}`).join(", ");
        parts.appendChild(p);
        for (const [index, part] of iso.parts.entries()) {
          const link = document.createElement("a");
          link.href = part.url;
          link.textContent = `Part ${index + 1}: ${part.name}`;
          link.style.cssText = "display:block;margin:6px 0;font-size:13px;";
          parts.appendChild(link);
        }
      }
    }
  } catch (error) {
    meta.textContent = "Release download is available on GitHub for now.";
  }
})();

function formatSize(bytes) {
  const values = ["B", "KB", "MB", "GB"];
  let size = Number(bytes) || 0;
  let index = 0;
  while (size >= 1024 && index < values.length - 1) {
    size /= 1024;
    index += 1;
  }
  return `${size.toFixed(size >= 10 ? 0 : 1)} ${values[index]}`;
}
