#!/usr/bin/env bash
# check-config.sh FRAGMENT DOTCONFIG
#
# Checks that every option in our kernel config fragment survived
# `make olddefconfig`. Kconfig drops an option without a word when its
# dependencies aren't met or a new kernel renamed it, which leaves a kernel
# that builds fine and then can't find its root disk. This script turns that
# into a build failure.
#
#   CONFIG_X=value         the final .config must have exactly this line
#   # CONFIG_X is not set  the final .config must not turn X on (absent is fine)
#
# Also fails if anything is built as a module (=m): the image has no modules.
set -euo pipefail

[ $# -eq 2 ] || {
	echo "usage: $0 FRAGMENT DOTCONFIG" >&2
	exit 2
}
fragment="$1"
dotconfig="$2"
[ -f "$fragment" ] || {
	echo "error: no fragment $fragment" >&2
	exit 2
}
[ -f "$dotconfig" ] || {
	echo "error: no config $dotconfig" >&2
	exit 2
}

# Prints the value X has in the final .config: its value, or "n" when it is
# "is not set" or missing.
actual() {
	local sym="$1" line
	line="$(grep -E "^${sym}=" "$dotconfig" | tail -n1 || true)"
	if [ -n "$line" ]; then
		printf '%s\n' "${line#*=}"
	else
		printf 'n\n'
	fi
}

checked=0
bad=0
n=0
while IFS= read -r line || [ -n "$line" ]; do
	n=$((n + 1))
	case "$line" in
	CONFIG_*=*)
		sym="${line%%=*}"
		want="${line#*=}"
		;;
	'# CONFIG_'*' is not set')
		sym="${line#\# }"
		sym="${sym%% *}"
		want=n
		;;
	'' | '#'*) continue ;;
	*)
		echo "error: $fragment:$n: can't read this line: $line" >&2
		exit 2
		;;
	esac
	[[ "$sym" =~ ^CONFIG_[A-Za-z0-9_]+$ ]] || {
		echo "error: $fragment:$n: bad symbol $sym" >&2
		exit 2
	}
	checked=$((checked + 1))
	got="$(actual "$sym")"
	if [ "$got" != "$want" ]; then
		echo "MISSING: $sym: fragment wants $want, final .config has $got  ($fragment:$n)"
		bad=$((bad + 1))
	fi
done <"$fragment"

modules="$(grep -E '^CONFIG_[A-Za-z0-9_]+=m$' "$dotconfig" || true)"
if [ -n "$modules" ]; then
	echo "MODULE: options built as modules (the image has none):"
	# shellcheck disable=SC2086 # one option per word
	printf '  %s\n' $modules
	bad=$((bad + 1))
fi

if [ "$bad" -ne 0 ]; then
	echo "check-config: $bad problem(s) in $checked options from $fragment" >&2
	exit 1
fi
echo "check-config: all $checked options from $(basename "$fragment") are in effect"
