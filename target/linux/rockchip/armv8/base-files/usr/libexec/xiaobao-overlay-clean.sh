#!/bin/sh
# Clean /overlay/upper after a firmware upgrade while preserving user-installed
# APK applications and whitelisted configuration.
#
# System files always come from the new /rom squashfs. Old overlay copies that
# would shadow new firmware files are removed, while:
#   - configuration paths (keep.d / sysupgrade.conf / etc/config) stay
#   - apk packages installed on top of the old firmware (old DB - new DB)
#     keep their files, init scripts, rc.d links, metadata and DB records
#
# Optional test root:  XIAOBAO_ROOT=/path xiaobao-overlay-clean.sh
# where /path contains rom/ and overlay/upper/.

set -u

ROOT="${XIAOBAO_ROOT:-}"
if [ -n "${1:-}" ] && [ "$1" != "--force" ]; then
	ROOT="$1"
fi
ROOT="${ROOT%/}"
if [ -n "$ROOT" ]; then
	[ -d "$ROOT" ] || { echo "[xiaobao-overlay-clean] test root $ROOT not found" >&2; exit 1; }
	ROOT=$(cd "$ROOT" && pwd)
fi
OVERLAY="$ROOT/overlay/upper"
ROM="$ROOT/rom"

log() { echo "[xiaobao-overlay-clean] $*"; }

if [ ! -d "$OVERLAY" ]; then
	log "no $OVERLAY, nothing to do"
	exit 0
fi
if [ ! -d "$ROM/lib/apk" ]; then
	log "no $ROM/lib/apk, skip"
	exit 0
fi

OLD_DB="$OVERLAY/lib/apk/db/installed"
NEW_DB="$ROM/lib/apk/db/installed"
if [ ! -f "$OLD_DB" ] || [ ! -f "$NEW_DB" ]; then
	log "apk database missing (old=$([ -f "$OLD_DB" ] && echo yes || echo no) new=$([ -f "$NEW_DB" ] && echo yes || echo no)), skip"
	exit 0
fi

TMP="${TMPDIR:-/tmp}/xiaobao-overlay-clean.$$"
rm -rf "$TMP"
mkdir -p "$TMP/old" "$TMP/new" || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

log "start root='${ROOT:-/}'"

# Preserve the old scripts.tar before pruning so user package scripts can be
# merged into the new firmware's scripts.tar.
OLD_SCRIPTS="$OVERLAY/lib/apk/db/scripts.tar"
if [ -f "$OLD_SCRIPTS" ]; then
	cp -f "$OLD_SCRIPTS" "$TMP/old-scripts.tar"
fi

# ---------------------------------------------------------------------------
# 1. Parse apk databases: old installed (overlay) vs new installed (/rom)
# ---------------------------------------------------------------------------
parse_db() {
	awk -v outdir="$2" -v names="$3" '
		function flush() {
			if (name != "") {
				print name >> names
				print block > (outdir "/" name ".stanza")
			}
			name = ""
			block = ""
		}
		/^$/ { flush(); next }
		{
			block = block $0 "\n"
			if (name == "" && $0 ~ /^P:/)
				name = substr($0, 3)
		}
		END { flush() }
	' "$1"
}

parse_db "$OLD_DB" "$TMP/old" "$TMP/old.names"
parse_db "$NEW_DB" "$TMP/new" "$TMP/new.names"
sort -u "$TMP/old.names" > "$TMP/old.sorted"
awk 'NR == FNR { new[$0] = 1; next } !($0 in new) { print }' \
	"$TMP/new.names" "$TMP/old.sorted" \
	| grep -vE '^(kmod-|kernel$)' > "$TMP/user.pkgs" || true
log "old packages: $(wc -l < "$TMP/old.sorted"), new packages: $(sort -u "$TMP/new.names" | wc -l), user packages: $(wc -l < "$TMP/user.pkgs")"

# ---------------------------------------------------------------------------
# 2. Build preservation manifests
# ---------------------------------------------------------------------------
: > "$TMP/keep.paths"
: > "$TMP/keep.patterns"

add_pattern() {
	[ -n "${1:-}" ] || return 0
	printf '%s\n' "$1" >> "$TMP/keep.patterns"
}

collect_patterns() {
	[ -f "$1" ] || return 0
	sed -e 's/[[:space:]]*$//' -e 's/^[[:space:]]*//' "$1" \
		| grep -v '^$' | grep -v '^#' >> "$TMP/keep.patterns" || true
}

# Configuration whitelists: new firmware defaults + old overlay additions
collect_patterns "$ROM/etc/sysupgrade.conf"
collect_patterns "$OVERLAY/etc/sysupgrade.conf"
for f in "$ROM"/lib/upgrade/keep.d/* "$OVERLAY"/lib/upgrade/keep.d/*; do
	[ -f "$f" ] && collect_patterns "$f"
done
# always keep UCI config and user-provided keep.d drop-ins
add_pattern "/etc/config/"
add_pattern "/lib/upgrade/keep.d/"

# Explicit persistent state stamps (not firmware files)
for p in \
	/etc/.istore_bootstrap.done \
	/etc/.istore_docker_data_root.done
do
	printf '%s\n' "$p" >> "$TMP/keep.paths"
done

# User-installed apk packages: files from .list + package metadata + conffiles
while IFS= read -r pkg; do
	[ -n "$pkg" ] || continue

	for f in "$OVERLAY/lib/apk/packages/$pkg".*; do
		[ -e "$f" ] || [ -L "$f" ] || continue
		printf '/lib/apk/packages/%s\n' "${f##*/}" >> "$TMP/keep.paths"
	done

	list="$OVERLAY/lib/apk/packages/$pkg.list"
	[ -f "$list" ] || list="$ROM/lib/apk/packages/$pkg.list"
	if [ -f "$list" ]; then
		while IFS= read -r p; do
			case "$p" in
				/lib/modules/*) continue ;;
				/*) printf '%s\n' "$p" >> "$TMP/keep.paths" ;;
			esac
		done < "$list"
	fi

	for cf in \
		"$OVERLAY/lib/apk/packages/$pkg.conffiles_static" \
		"$OVERLAY/lib/apk/packages/$pkg.conffiles" \
		"$OVERLAY/lib/apk/packages/$pkg.rusers"
	do
		[ -f "$cf" ] || continue
		while IFS= read -r p; do
			p="${p%%[[:space:]]*}"
			case "$p" in
				/*) printf '%s\n' "$p" >> "$TMP/keep.paths" ;;
			esac
		done < "$cf"
	done
done < "$TMP/user.pkgs"

sort -u "$TMP/keep.paths" > "$TMP/keep.exact"

# ---------------------------------------------------------------------------
# 3. Prune overlay: remove stale system files, keep manifest entries
# ---------------------------------------------------------------------------
: > "$TMP/kept.paths"
: > "$TMP/dropped.paths"

is_exact_keep() {
	grep -Fxq "$1" "$TMP/keep.exact"
}

path_preserved() {
	p="$1"
	if is_exact_keep "$p"; then
		return 0
	fi
	while IFS= read -r pat; do
		[ -n "$pat" ] || continue
		case "$pat" in
			*/)
				case "$p" in
					"$pat"*) return 0 ;;
				esac
				;;
			*)
				if [ "$p" = "$pat" ]; then
					return 0
				fi
				case "$p" in
					"$pat"/*) return 0 ;;
				esac
				;;
		esac
	done < "$TMP/keep.patterns"
	return 1
}

find "$OVERLAY" -mindepth 1 \
	\( -type f -o -type l -o -type c -o -type b -o -type p -o -type s \) \
	| while IFS= read -r f; do
	rel="${f#$OVERLAY}"

	# Whiteout char device
	if [ -c "$f" ]; then
		case "$rel" in
			/etc/uci-defaults/*)
				# Keep "already executed" markers for uci-defaults.
				printf '%s\n' "$rel" >> "$TMP/kept.paths"
				continue
				;;
			*)
				rm -f "$f"
				printf '%s\n' "$rel" >> "$TMP/dropped.paths"
				continue
				;;
		esac
	fi

	# App-store desktop entries: keep symlink only if target survives
	case "$rel" in
		/usr/share/linkeasefull/desktop-apps.d/*)
			if [ -L "$f" ]; then
				target=$(readlink "$f")
				case "$target" in
					/*) ;;
					*) target="/usr/share/linkeasefull/desktop-apps.d/$target" ;;
				esac
				if is_exact_keep "$target" || [ -e "$ROM$target" ]; then
					printf '%s\n' "$rel" >> "$TMP/kept.paths"
					continue
				fi
			fi
			;;
	esac

	# Quickstart app cards: preserve overlay-only user app cards
	case "$rel" in
		/usr/share/quickstart/cards.d/*)
			if [ ! -e "$ROM$rel" ]; then
				printf '%s\n' "$rel" >> "$TMP/kept.paths"
				continue
			fi
			;;
	esac

	# rc.d links belonging to preserved user-app init scripts
	case "$rel" in
		/etc/rc.d/*)
			if [ -L "$f" ]; then
				target=$(readlink "$f")
				init="/etc/init.d/${target##*/}"
				if is_exact_keep "$init"; then
					printf '%s\n' "$rel" >> "$TMP/kept.paths"
					continue
				fi
			fi
			;;
	esac

	if path_preserved "$rel"; then
		printf '%s\n' "$rel" >> "$TMP/kept.paths"
		continue
	fi

	rm -f "$f"
	printf '%s\n' "$rel" >> "$TMP/dropped.paths"
done

# Remove now-empty directories (preserved entries keep their parents)
find "$OVERLAY" -mindepth 1 -depth -type d | while IFS= read -r d; do
	rmdir "$d" 2>/dev/null || true
done

# Clear stale overlay opaque xattrs on surviving dirs so lower /rom merges in
if command -v setfattr >/dev/null 2>&1; then
	find "$OVERLAY" -mindepth 1 -type d | while IFS= read -r d; do
		setfattr -x trusted.overlay.opaque "$d" 2>/dev/null || true
	done
fi

# ---------------------------------------------------------------------------
# 4. Rebuild apk state: new /rom base + preserved user package records
# ---------------------------------------------------------------------------
mkdir -p "$OVERLAY/lib/apk/db" "$OVERLAY/etc/apk"
cp -f "$NEW_DB" "$OVERLAY/lib/apk/db/installed"
while IFS= read -r pkg; do
	[ -n "$pkg" ] || continue
	[ -f "$TMP/old/$pkg.stanza" ] || continue
	cat "$TMP/old/$pkg.stanza" >> "$OVERLAY/lib/apk/db/installed"
	printf '\n' >> "$OVERLAY/lib/apk/db/installed"
done < "$TMP/user.pkgs"

cp -f "$ROM/etc/apk/world" "$OVERLAY/etc/apk/world"
while IFS= read -r pkg; do
	[ -n "$pkg" ] || continue
	grep -Fxq "$pkg" "$OVERLAY/etc/apk/world" || printf '%s\n' "$pkg" >> "$OVERLAY/etc/apk/world"
done < "$TMP/user.pkgs"

# Merge scripts.tar: new firmware base + old user package scripts
mkdir -p "$TMP/scripts-new" "$TMP/scripts-old"
if [ -f "$ROM/lib/apk/db/scripts.tar" ] && [ -f "$TMP/old-scripts.tar" ]; then
	if tar -C "$TMP/scripts-new" -xf "$ROM/lib/apk/db/scripts.tar" 2>/dev/null \
	   && tar -C "$TMP/scripts-old" -xf "$TMP/old-scripts.tar" 2>/dev/null; then
		while IFS= read -r pkg; do
			[ -n "$pkg" ] || continue
			ver=$(sed -n 's/^V://p' "$TMP/old/$pkg.stanza" | head -n 1)
			[ -n "$ver" ] || continue
			for f in "$TMP/scripts-old/$pkg-$ver".*; do
				[ -e "$f" ] || continue
				cp -f "$f" "$TMP/scripts-new/"
			done
		done < "$TMP/user.pkgs"
		(
			cd "$TMP/scripts-new" || exit 1
			set -- *
			[ -e "$1" ] || exit 1
			tar -cf "$OVERLAY/lib/apk/db/scripts.tar" *
		) || cp -f "$ROM/lib/apk/db/scripts.tar" "$OVERLAY/lib/apk/db/scripts.tar"
	else
		cp -f "$ROM/lib/apk/db/scripts.tar" "$OVERLAY/lib/apk/db/scripts.tar"
	fi
fi

# Remove old opkg database remnants if their directory was not pruned
rm -rf "$OVERLAY/usr/lib/opkg" 2>/dev/null || true

[ -n "$ROOT" ] || sync

log "kept entries: $(wc -l < "$TMP/kept.paths"), dropped entries: $(wc -l < "$TMP/dropped.paths"), kept user packages: $(wc -l < "$TMP/user.pkgs")"
log "done"
exit 0