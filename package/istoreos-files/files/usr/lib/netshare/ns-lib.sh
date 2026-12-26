#!/bin/sh
# netshare 纯函数库（无副作用：不写文件、不调用 uci/procd）
# 由 /etc/init.d/netshare source；输入全部走参数，结果打印到 stdout。
# 返回 0=成功 / 非 0=失败。

# ns_user_valid NAME
# 合法登录名：^[A-Za-z_][A-Za-z0-9_-]{0,31}$ 且不是 root / nobody
ns_user_valid() {
	case "$1" in
		''|root|nobody) return 1 ;;
	esac
	printf '%s' "$1" | grep -Eq '^[A-Za-z_][A-Za-z0-9_-]{0,31}$'
}

# ns_share_name_valid NAME
# 合法共享名：^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$（不得以 - / . 开头）
ns_share_name_valid() {
	printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$'
}

# ns_resolve_role USER RW_LIST RO_LIST
# 打印 rw / ro；都不在则无输出并返回 1。列表可用空格或逗号分隔，容忍空值。
# 词匹配必须精确：hxp 不匹配 hxp2。
ns_resolve_role() {
	local user="$1" rw ro
	[ -n "$user" ] || return 1
	rw=" $(printf '%s' "$2" | tr ',\t' '  ') "
	ro=" $(printf '%s' "$3" | tr ',\t' '  ') "
	case "$rw" in
		*" $user "*) printf 'rw\n'; return 0 ;;
	esac
	case "$ro" in
		*" $user "*) printf 'ro\n'; return 0 ;;
	esac
	return 1
}

# ns_alloc_ports EXISTING_PAIRS USERS BASE RESERVED
#   EXISTING_PAIRS: 该共享上次的 "user=port ..."（空串允许）
#   USERS:         需要的用户（空格分隔，去重后按顺序处理）
#   BASE:          端口下界（<1024 或非数字时按 6086）
#   RESERVED:      其它共享已占用的端口（空格分隔）
# 输出新的 "user=port ..."（按 USERS 顺序）。
#   保留 EXISTING 中属于 USERS、端口 1024-65535、不重复、不在 RESERVED 的项；
#   其余用户取 >= BASE 的最小未占端口；
#   端口耗尽（>65535）则该用户不输出，stderr 打 ns_alloc_ports: no free port for <user>。
ns_alloc_ports() {
	local existing="$1" users="$2" base="$3" reserved="$4"
	local out="" used=" " seen_users=" " u tok p

	case "$base" in
		''|*[!0-9]*) base=6086 ;;
	esac
	[ "$base" -ge 1024 ] 2>/dev/null || base=6086

	for tok in $reserved; do
		case "$tok" in
			''|*[!0-9]*) continue ;;
		esac
		case "$used" in
			*" $tok "*) ;;
			*) used="$used$tok " ;;
		esac
	done

	for u in $users; do
		case "$seen_users" in
			*" $u "*) continue ;;
		esac
		seen_users="$seen_users$u "

		p=""
		for tok in $existing; do
			case "$tok" in
				*=*)
					if [ "${tok%%=*}" = "$u" ]; then
						p="${tok#*=}"
						break
					fi
					;;
			esac
		done

		# 规范化为纯十进制数字（去前导 0），非法则丢弃
		case "$p" in
			''|*[!0-9]*) p="" ;;
		esac
		if [ -n "$p" ]; then
			while [ -n "$p" ] && [ "${p#0}" != "$p" ]; do
				p="${p#0}"
			done
			[ -n "$p" ] || p=""
		fi
		if [ -n "$p" ]; then
			if [ "$p" -lt 1024 ] || [ "$p" -gt 65535 ]; then
				p=""
			fi
		fi
		if [ -n "$p" ]; then
			case "$used" in
				*" $p "*) p="" ;;
			esac
		fi

		if [ -z "$p" ]; then
			p="$base"
			while [ "$p" -le 65535 ]; do
				case "$used" in
					*" $p "*) p=$((p + 1)) ;;
					*) break ;;
				esac
			done
			if [ "$p" -gt 65535 ]; then
				printf 'ns_alloc_ports: no free port for %s\n' "$u" >&2
				continue
			fi
		fi

		used="$used$p "
		out="${out:+$out }$u=$p"
	done

	printf '%s\n' "$out"
	return 0
}

# ns_smb_list VAL
# 把用户列表规整为 samba 形式："hxp  readonly,hxp2" -> "hxp readonly hxp2"
# （逗号/制表符转空格、去重、去空、保序）
ns_smb_list() {
	local out="" seen=" " w
	set -f
	for w in $(printf '%s' "$1" | tr ',\t' '  '); do
		case "$seen" in
			*" $w "*) continue ;;
		esac
		seen="$seen$w "
		out="${out:+$out }$w"
	done
	set +f
	printf '%s\n' "$out"
}

# ns_smb_escape PATH
# samba 路径转义：非空则原样输出（本次不做特殊字符处理）
ns_smb_escape() {
	[ -n "$1" ] || return 0
	printf '%s\n' "$1"
}