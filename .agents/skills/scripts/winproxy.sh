# Follow the Windows system proxy per shell, so toggling the host proxy needs no WSL restart.
# Mirrored networking: inside WSL, Windows' 127.0.0.1 is reachable directly.
# stdin must be redirected for reg.exe: when this file is sourced by a script fed through
# stdin (wsl.exe ... bash -s <<'EOS'), an interop exe would eat the rest of the script.
_win_inet=$(/mnt/c/Windows/System32/reg.exe query "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings" </dev/null 2>/dev/null | tr -d '\r')
if printf '%s\n' "$_win_inet" | grep -qE '^ +ProxyEnable +REG_DWORD +0x1$'; then
    _win_proxy=$(printf '%s\n' "$_win_inet" | awk '/^ +ProxyServer +REG_SZ / {print $NF; exit}')
    case "$_win_proxy" in
        *\;*) _win_proxy=$(printf '%s' "$_win_proxy" | tr ';' '\n' | awk -F= '$1=="http"{print $2; exit}') ;;
    esac
    if [ -n "$_win_proxy" ]; then
        export http_proxy="http://$_win_proxy" https_proxy="http://$_win_proxy" \
               HTTP_PROXY="http://$_win_proxy" HTTPS_PROXY="http://$_win_proxy"
        export no_proxy="localhost,127.0.0.1,::1,*.local" NO_PROXY="localhost,127.0.0.1,::1,*.local"
    fi
else
    unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY
fi
unset _win_inet _win_proxy
