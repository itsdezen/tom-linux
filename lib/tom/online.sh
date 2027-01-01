#!/bin/bash
# Packages that need the internet: whether there is a connection, and building
# packages from the Arch User Repository (AUR).
#
# Install only what is missing, and check that it really arrived. An AUR
# helper runs as the user and calls sudo; Tom changes packages as root behind
# polkit, where makepkg refuses to run, so the rest is done here:
#
# - A package comes from the AUR only if a module, an app or the caller of
#   `tom pkg aur-add` says so. A name that pacman does not know is an error,
#   never a reason to look there. The package lists win if they have it.
# - Nobody but the account "tom-build" runs what the AUR says, in a directory
#   that is deleted afterwards. Root installs dependencies and the results.
# - The network is used by tom_aur_resolve and tom_aur_install, and by nothing
#   else in this file but the question to NetworkManager.

# shellcheck shell=bash

# Packages that were said to come from the AUR, one per line.
TOM_AUR_PACKAGES=""
TOM_AUR_URL=https://aur.archlinux.org
TOM_AUR_KEYSERVER=hkps://keyserver.ubuntu.com
TOM_AUR_BUILDER=tom-build

# "none", "portal", "limited" or "full", as NetworkManager sees it; "" if
# there is nobody to ask.
tom_online_state() {
  local answer=""
  if command -v nmcli >/dev/null 2>&1; then
    answer=$(LC_ALL=C nmcli networking connectivity 2>/dev/null) || answer=""
  fi
  [[ $answer == unknown ]] || printf '%s' "$answer"
}

# Why nothing can be downloaded now, or nothing.
tom_online_problem() {
  case "$(tom_online_state)" in
    none | limited) printf 'This computer is offline. Connect it, then try again.' ;;
    portal) printf 'This network wants you to sign in first.' ;;
  esac
}

# Stop where a download could not work, before anything has changed.
tom_online_require() { # <what needs it>
  local problem
  [[ $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  problem=$(tom_online_problem)
  [[ -z $problem ]] || tom_die "$1 needs the internet, so nothing was changed. $problem"
}

# --- what comes from where ---------------------------------------------------------

tom_aur_declare() {
  TOM_AUR_PACKAGES=$(tom_lines_union "$TOM_AUR_PACKAGES" "$1")
}

# Those of the packages in $1 that have to be built from the AUR.
tom_aur_among() {
  local declared lists
  declared=$(tom_lines_intersect "$1" "$TOM_AUR_PACKAGES")
  [[ -n $declared && $TOM_PACKAGE_BACKEND == pacman ]] || return 0
  lists=$(pacman -Slq 2>/dev/null) || lists=""
  tom_lines_subtract "$declared" "$lists"
}

# What the AUR knows about the packages in $1, as lines
# "name<tab>base<tab>version<tab>depends<tab>makedepends<tab>provides", the last
# three with spaces between names. Packages that it does not have are left out.
tom_aur_info() {
  local names=() name query answer
  while IFS= read -r name; do [[ -z $name ]] || names+=("$name"); done <<<"$1"
  # Many names would make an address that is too long.
  while ((${#names[@]})); do
    query=()
    for name in "${names[@]:0:50}"; do query+=(--data-urlencode "arg[]=$name"); done
    names=("${names[@]:50}")
    if ! answer=$(curl -q -sSf --proto '=https' --connect-timeout 15 --max-time 60 --retry 2 -A tom \
      -G "${query[@]}" "$TOM_AUR_URL/rpc/v5/info") ||
      ! jq -e '.type == "multiinfo" and (.results | type) == "array"' <<<"$answer" >/dev/null 2>&1; then
      echo "Error: the AUR could not be reached" >&2
      return 1
    fi
    # Names become paths and arguments, so nothing else is let through.
    jq -r 'def names: [.[]? | capture("^(?<name>[A-Za-z0-9@._+-]+)(?<version>[<>=][A-Za-z0-9:.~_+<>=-]+)?$") | .name + (.version // "")] | join(" ");
      .results[] | select([.Name, .PackageBase] | all(test("^[a-z0-9][a-z0-9@._+-]*$"))) | select(.Version | test("^[A-Za-z0-9:.~_+-]+$"))
      | [.Name, .PackageBase, .Version, (.Depends | names), (.MakeDepends | names), (.Provides | names)] | join("\t")' <<<"$answer" || return 1
  done
}

# Everything that building the packages in $1 takes. Changes nothing. Sets:
#   TOM_AUR_ROWS  "name|version|base|run" or "…|build" for each package of the
#                 AUR; "build" if it is only needed for building others
#   TOM_AUR_BASES what to build, in this order
#   TOM_AUR_RUN, TOM_AUR_BUILD  packages from the package lists that are missing
#                 for running and for building
tom_aur_resolve() {
  local wanted=$1 frontier=$1 rows name base version depends makedepends provides dep bare missing_deps missing_pkgs unknown next kind
  local -A at=() versions=() run=() make=() offered=() source=() seen=() needed=() placed=() listed=() installed=() inside=()
  TOM_AUR_ROWS="" TOM_AUR_BASES="" TOM_AUR_RUN="" TOM_AUR_BUILD=""
  # Looked up often, and the package lists have more than ten thousand names.
  while IFS= read -r name; do [[ -z $name ]] || listed[$name]=1; done < <(pacman -Slq 2>/dev/null)
  rows=$(tom_backend_installed) || return 1
  while IFS= read -r name; do [[ -z $name ]] || installed[$name]=1; done <<<"$rows"

  while [[ -n $frontier ]]; do
    rows=$(tom_aur_info "$frontier") || return 1
    next="" missing_deps=() unknown=()
    # Not a tab: read would take two of them for one.
    while IFS=$'\x1f' read -r name base version depends makedepends provides; do
      [[ -n $name ]] || continue
      inside[$base]+=" $name"
      at[$name]=$base versions[$name]=$version run[$name]=$depends make[$name]=$makedepends
      for dep in $provides; do offered[${dep%%[<>=]*}]=$name; done
      for dep in $depends $makedepends; do missing_deps+=("$dep"); done
    done <<<"${rows//$'\t'/$'\x1f'}"
    while IFS= read -r name; do
      if [[ -z $name || -n ${at[$name]:-} ]]; then continue; fi
      if [[ -n ${offered[$name]:-} ]]; then source[$name]=${offered[$name]}; continue; fi
      if [[ -n ${needed[$name]:-} ]]; then
        echo "Error: '${needed[$name]}' needs '$name', which is neither in the package lists nor in the AUR" >&2
      else
        echo "Error: the AUR does not have '$name'" >&2
      fi
      return 1
    done <<<"$frontier"
    if ((${#missing_deps[@]})); then
      # It prints what is missing, and then it fails.
      while IFS= read -r dep; do
        bare=${dep%%[<>=]*}
        if [[ -z $bare || -n ${source[$bare]:-} || -n ${at[$bare]:-} ]]; then continue; fi
        if [[ -n ${installed[$bare]:-} ]]; then
          # Updating only this one could break what else uses it.
          echo "Error: another version of '$bare' is needed than the one that is installed ($dep)" >&2
          return 1
        fi
        source[$bare]=lists
        if [[ -z ${listed[$bare]:-} ]]; then
          unknown+=("$bare")
          for name in "${!at[@]}"; do
            [[ " ${run[$name]} ${make[$name]} " != *" $dep "* ]] || needed[$bare]=$name
          done
        fi
      done < <(pacman -T -- "${missing_deps[@]}" 2>/dev/null | LC_ALL=C sort -u)
    fi
    if ((${#unknown[@]})); then
      # A package of the lists may provide them under another name.
      while IFS= read -r bare; do
        [[ -n $bare ]] || continue
        source[$bare]=aur next+=$bare$'\n'
      done < <(LC_ALL=C pacman -Sp --print-format %n -- "${unknown[@]}" 2>&1 >/dev/null | sed -n 's/^error: target not found: //p')
    fi
    frontier=$next
  done

  # What is needed for running, starting from what was asked for.
  local queue=() uses
  while IFS= read -r name; do [[ -z $name ]] || queue+=("$name"); done <<<"$wanted"
  while ((${#queue[@]})); do
    name=${queue[0]}
    queue=("${queue[@]:1}")
    [[ -z ${seen[$name]:-} ]] || continue
    seen[$name]=run
    for dep in ${run[$name]}; do
      bare=${dep%%[<>=]*}
      case "${source[$bare]:-}" in
        lists) TOM_AUR_RUN+=$bare$'\n' ;;
        aur) queue+=("$bare") ;;
        "") [[ -z ${at[$bare]:-} ]] || queue+=("$bare") ;;
        *) queue+=("${source[$bare]}") ;;
      esac
    done
  done
  TOM_AUR_RUN=$(tom_lines_sorted_unique <<<"$TOM_AUR_RUN")
  for bare in "${!source[@]}"; do [[ ${source[$bare]} != lists ]] || TOM_AUR_BUILD+=$bare$'\n'; done
  TOM_AUR_BUILD=$(tom_lines_subtract "$(tom_lines_sorted_unique <<<"$TOM_AUR_BUILD")" "$TOM_AUR_RUN")

  # Each base after the ones that it needs.
  local left=() waiting ready
  while IFS= read -r base; do [[ -z $base ]] || left+=("$base"); done < <(printf '%s\n' "${at[@]}" | LC_ALL=C sort -u)
  while ((${#left[@]})); do
    waiting=()
    for base in "${left[@]}"; do
      ready=1
      for name in ${inside[$base]}; do
        for dep in ${run[$name]} ${make[$name]}; do
          bare=${dep%%[<>=]*} uses=${dep%%[<>=]*}
          [[ -z ${source[$bare]:-} || ${source[$bare]} == lists || ${source[$bare]} == aur ]] || uses=${source[$bare]}
          uses=${at[$uses]:-}
          if [[ -n $uses && $uses != "$base" && -z ${placed[$uses]:-} ]]; then ready=0; break 2; fi
        done
      done
      if ((ready)); then placed[$base]=1 TOM_AUR_BASES+=$base$'\n'; else waiting+=("$base"); fi
    done
    if ((${#waiting[@]} == ${#left[@]})); then
      echo "Error: these packages of the AUR need each other: ${waiting[*]}" >&2
      return 1
    fi
    left=("${waiting[@]}")
  done
  TOM_AUR_BASES=${TOM_AUR_BASES%$'\n'}
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    kind=${seen[$name]:-build}
    TOM_AUR_ROWS+="$name|${versions[$name]}|${at[$name]}|$kind"$'\n'
  done < <(printf '%s\n' "${!at[@]}" | LC_ALL=C sort)
  TOM_AUR_ROWS=${TOM_AUR_ROWS%$'\n'}
}

# --- building ------------------------------------------------------------------------

# Where packages are built. Tests build as the user they run as, elsewhere; root
# does not listen to them.
tom_aur_place() {
  if ((EUID == 0)); then
    printf '/var/cache/tom/aur'
  else
    printf '%s' "${TOM_AUR_TEST_DIR:-}"
  fi
}

# Whether this computer can build packages, before anything has changed.
tom_aur_ready() {
  local tool
  if [[ -z $(tom_aur_place) ]]; then
    echo "Error: building packages from the AUR needs an administrator" >&2
    return 1
  fi
  if ((EUID == 0)) && [[ -n $TOM_TARGET_ROOT ]]; then
    echo "Error: packages from the AUR can only be built for the running system" >&2
    return 1
  fi
  for tool in curl jq flock makepkg gpg setpriv pkill; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "Error: building packages from the AUR needs the program '$tool'" >&2
      return 1
    fi
  done
  if ((EUID == 0)) && ! getent passwd "$TOM_AUR_BUILDER" >/dev/null; then
    echo "Error: the account '$TOM_AUR_BUILDER' that builds packages is missing (run: systemd-sysusers)" >&2
    return 1
  fi
}

# Run a program in directory $1 as the account that builds, with nothing of the
# environment and no way to become someone else.
tom_aur_as_builder() {
  local dir=$1 drop=() clean
  shift
  if ((EUID == 0)); then
    drop=(setpriv --reuid "$TOM_AUR_BUILDER" --regid "$TOM_AUR_BUILDER" --clear-groups --inh-caps=-all --no-new-privs)
  fi
  clean=(env -i -C "$dir" "HOME=$TOM_AUR_WORK/home" "USER=$TOM_AUR_BUILDER" "LOGNAME=$TOM_AUR_BUILDER" LC_ALL=C.UTF-8
    PATH=/usr/bin:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl
    "GNUPGHOME=$TOM_AUR_WORK/gnupg" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
    "PKGDEST=$TOM_AUR_WORK/out" "SRCDEST=$TOM_AUR_WORK/sources" "BUILDDIR=$TOM_AUR_WORK/build" PKGEXT=.pkg.tar)
  # Stand-ins for the programs, for tests.
  if ((EUID != 0)); then clean+=("PATH=$PATH" "PC=${PC:-}"); fi
  "${drop[@]}" "${clean[@]}" "$@" </dev/null 8>&- 9>&-
}

# End what a build left running, so that nothing can change its results.
tom_aur_quiet() {
  local _
  ((EUID == 0)) || return 0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pkill -KILL -u "$TOM_AUR_BUILDER" || return 0
    sleep 0.1
  done
  echo "Error: programs of a build could not be ended" >&2
  return 1
}

# Take away what only building needed, and the files of the build. Packages that
# were here before stay, whatever pacman thinks of them.
tom_aur_cleanup() {
  local before=$1 names=() name now
  tom_aur_quiet || true
  while now=$(pacman -Qdttq 2>/dev/null) && now=$(tom_lines_subtract "$now" "$before") && [[ -n $now ]]; do
    names=()
    while IFS= read -r name; do names+=("$name"); done <<<"$now"
    if ! pacman -Rn --noconfirm -- "${names[@]}"; then
      echo "tom: warning: packages that only building needed are still here: ${names[*]}" >&2
      break
    fi
  done
  rm -rf -- "${TOM_AUR_AREA:?}"
}

# Get what builds package base $1, and see whether it can work here.
tom_aur_fetch() {
  local base=$1 dir=$TOM_AUR_WORK/recipes/$1 about arches keys=() key
  if ! tom_aur_as_builder "$TOM_AUR_WORK" git clone --quiet --depth 1 -- "$TOM_AUR_URL/$base.git" "$dir" ||
    ! about=$(tom_aur_as_builder "$dir" cat .SRCINFO) || [[ -z $about ]]; then
    echo "Error: the AUR could not be reached for '$base'" >&2
    return 1
  fi
  arches=$(sed -n 's/^[[:space:]]*arch = //p' <<<"$about")
  if ! tom_lines_contains "$arches" any && ! tom_lines_contains "$arches" "$(uname -m)"; then
    echo "Error: the AUR package '$base' is not made for this kind of computer ($(uname -m))" >&2
    return 1
  fi
  # makepkg takes a signature only from exactly these keys, but it does not get
  # them. If one cannot be found, it says so.
  while IFS= read -r key; do
    [[ ! $key =~ ^[0-9A-Fa-f]{40}$ ]] || keys+=("$key")
  done < <(sed -n 's/^[[:space:]]*validpgpkeys = //p' <<<"$about" | LC_ALL=C sort -u)
  if ((${#keys[@]})); then
    tom_aur_as_builder "$dir" gpg --batch --quiet --keyserver "$TOM_AUR_KEYSERVER" --recv-keys "${keys[@]}" ||
      echo "tom: warning: not every key that signs '$base' could be found" >&2
  fi
}

# Build package base $1 and install those of its packages that are wanted.
tom_aur_build() {
  local base=$1 file name names files=() found=""
  names=$(awk -F '|' -v base="$base" '$3 == base { print $1 }' <<<"$TOM_AUR_ROWS")
  tom_aur_as_builder "$TOM_AUR_WORK" sh -c 'rm -rf out build && mkdir out build' || return 1
  if ! tom_aur_as_builder "$TOM_AUR_WORK/recipes/$base" makepkg --noconfirm --nocheck --cleanbuild --force --noprogressbar; then
    echo "Error: the AUR package '$base' could not be built" >&2
    return 1
  fi
  tom_aur_quiet || return 1
  # From here on, only root can change them.
  for file in "$TOM_AUR_WORK"/out/*.pkg.tar; do
    [[ -f $file && ! -L $file ]] || continue
    name=$(pacman -Qqp -- "$file" 2>/dev/null) || continue
    if ! tom_lines_contains "$names" "$name" || tom_lines_contains "$found" "$name"; then continue; fi
    cp -- "$file" "$TOM_AUR_AREA/ready/$name.pkg.tar" || return 1
    files+=("$TOM_AUR_AREA/ready/$name.pkg.tar")
    found=$(tom_lines_union "$found" "$name")
  done
  if [[ $(tom_lines_sorted_unique <<<"$names") != "$found" ]]; then
    echo "Error: the AUR package '$base' could not be built: it did not make $(tom_lines_inline "$(tom_lines_subtract "$names" "$found")")" >&2
    return 1
  fi
  echo "built $base from the AUR"
  pacman -U --noconfirm --asdeps -- "${files[@]}" || return 1
  rm -f -- "${files[@]}"
}

# Install the packages in $1, one per line, from the AUR, and with them those in
# $2 from the package lists. A subshell, so that cleaning up has traps of its own
# next to those of the module engine.
tom_aur_install() (
  wanted=$1 listed=${2:-}
  tom_aur_ready || exit 1
  problem=$(tom_online_problem)
  if [[ -n $problem ]]; then
    echo "Error: the AUR could not be reached. $problem" >&2
    exit 1
  fi
  place=$(tom_aur_place)
  umask 022
  mkdir -p -- "$place" || exit 1
  exec 9>>"$place/lock" || exit 1
  if ! flock -w 5 9; then
    echo "Error: another package is being built from the AUR" >&2
    exit 1
  fi

  before=$(tom_backend_installed) || exit 1
  # Left behind by a build that was cut off. Nobody else is here now.
  tom_aur_quiet || exit 1
  rm -rf -- "${place:?}"/build.??????
  TOM_AUR_AREA=$(mktemp -d "$place/build.XXXXXX") || exit 1
  TOM_AUR_WORK=$TOM_AUR_AREA/work
  trap 'tom_aur_cleanup "$before"' EXIT
  trap 'exit 130' INT TERM HUP
  chmod 711 "$TOM_AUR_AREA" && mkdir -m 700 "$TOM_AUR_AREA/ready" "$TOM_AUR_WORK" || exit 1
  if ((EUID == 0)); then chown "$TOM_AUR_BUILDER:$TOM_AUR_BUILDER" "$TOM_AUR_WORK" || exit 1; fi
  tom_aur_as_builder "$TOM_AUR_WORK" sh -c 'mkdir home recipes sources && mkdir -m 700 gnupg &&
    echo "OPTIONS+=(!debug)" >home/.makepkg.conf' || exit 1

  # Everything that can be found out is, before the first package comes.
  tom_aur_resolve "$wanted" || exit 1
  names=()
  while IFS= read -r name; do [[ -z $name ]] || names+=("$name"); done < <(pacman -T base-devel git)
  if ((${#names[@]})); then pacman -S --needed --noconfirm --asdeps "${names[@]}" || exit 1; fi
  while IFS= read -r base; do tom_aur_fetch "$base" || exit 1; done <<<"$TOM_AUR_BASES"

  tom_backend_install_listed "$listed" || exit 1
  # One of them may have come as a tool just now, and must not leave as one.
  tom_backend_mark asexplicit "$listed" || exit 1
  names=()
  while IFS= read -r name; do [[ -z $name ]] || names+=("$name"); done <<<"$TOM_AUR_RUN"$'\n'"$TOM_AUR_BUILD"
  if ((${#names[@]})); then pacman -S --needed --noconfirm --asdeps "${names[@]}" || exit 1; fi

  step=0 steps=$(grep -c . <<<"$TOM_AUR_BASES")
  while IFS= read -r base; do
    step=$((step + 1))
    echo "building $base from the AUR ($step of $steps)..."
    tom_aur_build "$base" || exit 1
    tom_backend_mark asexplicit "$(tom_lines_intersect "$wanted" "$(tom_backend_installed)")" || exit 1
  done <<<"$TOM_AUR_BASES"

  # pacman may have been content without them.
  missing_pkgs=$(tom_lines_subtract "$wanted" "$(tom_backend_installed)")
  if [[ -n $missing_pkgs ]]; then
    echo "Error: did not install: $(tom_lines_inline "$missing_pkgs")" >&2
    exit 1
  fi
)

# What pacman and Tom said in the output $1, without what builds print. That can
# look like anything, also like a complaint.
tom_aur_said() {
  awk '/^building [^ ]+ from the AUR \([0-9]+ of [0-9]+\)\.\.\.$/ { quiet = 1 }
    /^built [^ ]+ from the AUR$/ || /^Error: the AUR / || /^tom: / { quiet = 0 }
    !quiet' <<<"$1"
}
