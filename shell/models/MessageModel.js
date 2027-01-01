// What `tom` says in English, in the language of the shell. The commands print
// whole sentences, so each is recognized by its words; one that is not known
// here stays as it is. testbed/scenarios/s0-shell-i18n.sh compares this list
// with the sources of the commands.

var KNOWN = [
  // Install Software: lib/tom/catalog-jobs.sh
  ["no_pacman_apps", /^This computer has no pacman, so apps cannot be installed or removed\.$/],
  ["no_polkit", /^Asking for an administrator needs the package polkit\.$/],
  ["needed", /^(.+) is needed by (.+), and so it stays\.$/, ["name", "names"]],
  ["busy", /^Another program is installing or updating software\. Try again when it has finished\.$/],
  ["not_listed", /^(.+) is not in the package lists of this computer\. They may be out of date: install the updates first\.$/, ["name"]],
  ["newer", /^The package servers have a newer version by now\. Install the updates first, then try again\.$/],
  ["offline", /^This computer is offline\. Connect it, then try again\.$/],
  ["portal", /^This network wants you to sign in first\.$/],
  ["unreachable", /^The package servers could not be reached\. Try again later\.$/],
  ["space", /^There is not enough free space on the disk\. Make some, then try again\.$/],
  ["trust", /^A downloaded file could not be verified, so nothing was installed\. Install the updates first, then try again\.$/],
  ["package_conflict", /^(.+) cannot be installed next to something that is already here\.$/, ["name"]],
  ["need_missing", /^Something that (.+) needs cannot be found\. Install the updates first, then try again\.$/, ["name"]],
  ["no_app", /^The package of (.+) contains no app, so it was removed again\. This is a mistake in the catalog\.$/, ["name"]],
  ["app_missing", /^(.+) is installed, but its app is missing\. Remove it, then install it again\.$/, ["name"]],
  ["changing", /^something else is being installed or removed\. Try again when it has finished$/],
  ["plan_changed", /^what would change is different by now\. Look at it again$/],
  ["installed", /^(.+) is already installed\.$/, ["name"]],
  ["not_installed", /^(.+) is not installed\.$/, ["name"]],
  ["permission", /^This needs the permission of an administrator, which was not given\.$/],
  ["half_done", /^This was interrupted, so it may be half done\. Try again\.$/],
  ["failed_install", /^(.+) could not be installed\.$/, ["name"]],
  ["failed_add", /^(.+) could not be added\.$/, ["name"]],
  ["failed_apply", /^(.+) could not be repaired\.$/, ["name"]],
  ["failed_remove", /^(.+) could not be removed\.$/, ["name"]],
  ["aur_unreachable", /^The AUR could not be reached\. Try again later\.$/],
  ["aur_missing", /^(.+) cannot be built any more: something is missing in the AUR\.$/, ["name"]],
  ["aur_versions", /^The AUR needs other versions of what is installed\. Install the updates first, then try again\.$/],
  ["aur_platform", /^(.+) has a package that is not made for this kind of computer\.$/, ["name"]],
  ["aur_busy", /^Another package is being built\. Try again when it has finished\.$/],
  ["aur_build", /^A package of (.+) could not be built from the AUR\. That is a mistake there, or its servers are busy\.$/, ["name"]],
  ["aur_system", /^This computer cannot build packages from the AUR: (.+)\.$/, ["problem"]],
  // Modules: lib/tom/modules.sh
  ["module_here", /^(.+) is already here\.$/, ["name"]],
  ["module_not_here", /^(.+) is not here\.$/, ["name"]],
  ["modules_complete", /^Nothing of your modules is missing\.$/],
  ["module_core", /^(.+) cannot be removed, because a part of Tom itself would go with it: (.+)\.$/, ["name", "names"]],
  ["no_pacman_modules", /^This computer has no pacman, so modules cannot be added or removed\.$/],
  ["no_systemd", /^This computer has no systemd, so modules cannot be added or removed\.$/],
  ["undo_failed", /^Changing (.+) failed, and not everything could be undone\. Repair your modules: tom modules apply\.$/, ["name"]],
  ["interrupted", /^This was interrupted, so the changes were undone\.$/],
  ["module_conflict_remove", /^(.+) and (.+) cannot be here together\. Remove (.+) first\.$/, ["first", "second", "remove"]],
  ["module_conflict", /^(.+) and (.+) cannot be here together\.$/, ["first", "second"]],
  ["need_unknown", /^(.+) needs "(.+)", which no module of Tom offers yet\.$/, ["name", "need"]],
  ["need_choice", /^(.+) needs "(.+)"\. Add one of these first: (.+)\.$/, ["name", "need", "names"]],
  ["module_gone", /^The module "(.+)" was added before, but this version of Tom does not have it\.$/, ["name"]],
  ["file_in_way", /^The file (.+) is in the way, and it is not from Tom\. Move it elsewhere, then try again\.$/, ["file"]],
  ["script_remove", /^A script of (.+) that cleans up failed, so nothing was changed\.$/, ["name"]],
  ["script_add", /^A script of (.+) that sets it up failed, so the changes were undone\.$/, ["name"]],
  ["service", /^The service (.+) could not be turned on or off, so the changes were undone\.$/, ["service"]],
  ["module_mistake", /^This cannot be done because of a mistake in the modules: (.+)\.$/, ["problem"]],
  ["record", /^The list of your modules \((.+)\) is damaged\.$/, ["file"]],
  ["packages_not_listed", /^(.+) needs packages that are not in the package lists of this computer: (.+)\. They may be out of date: install the updates first\.$/, ["name", "packages"]],
  // Hardware that needs attention: bin/tom-rollcall
  ["hint_platform", /^platform could not be determined$/],
  ["hint_no_gpu", /^no GPU detected; software rendering may be required$/],
  ["hint_gpu_driver", /^GPU detected without a bound driver$/],
  ["hint_gpu_vendor", /^GPU vendor (.+) is not recognised by Tom hardware setup$/, ["vendor"]],
  ["hint_nvidia_driver", /^NVIDIA GPU present without an NVIDIA or nouveau driver$/],
  ["hint_nvidia_old", /^NVIDIA GPU is older than the supported Maxwell or newer driver range$/],
  ["hint_wifi", /^Wi-Fi hardware found without a wireless interface$/],
  ["hint_webcam", /^video device nodes exist but no capture-capable webcam was found$/]
]

// `names` are the translated names of modules by their English ones.
function translate(text, t, names) {
  if (typeof t !== "function" || !text) return text || ""
  for (var i = 0; i < KNOWN.length; i++) {
    var found = KNOWN[i][1].exec(text)
    if (!found) continue
    var values = {}
    ;(KNOWN[i][2] || []).forEach(function(name, at) { values[name] = named(found[at + 1], names) })
    return t("shell.message." + KNOWN[i][0], values, text)
  }
  return text
}

function named(text, names) {
  return names ? text.split(", ").map(function(name) { return Object.prototype.hasOwnProperty.call(names, name) ? names[name] : name }).join(", ") : text
}

// "no GPU detected" as a sentence of its own.
function hint(text, t) {
  var said = translate(text, t)
  return said.charAt(0).toUpperCase() + said.slice(1) + (/\.$/.test(said) ? "" : ".")
}

if (typeof module !== "undefined") {
  module.exports = { KNOWN: KNOWN, translate: translate, named: named, hint: hint }
}
