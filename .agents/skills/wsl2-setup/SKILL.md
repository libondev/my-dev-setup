---
disable-model-invocation: true
name: wsl2-setup
description: 在新 Windows 电脑上从零安装 WSL2 + Ubuntu 并配置国内镜像、Go/Rust/Node/Bun/Python/uv 及代理自动跟随的开发环境。初始化或复刻 WSL2 开发环境时使用。
---

# WSL2 开发环境搭建（Windows 11）

已在 Windows 11 24H2 (26100)、WSL 3.0.5、Ubuntu 26.04.1 LTS、32GB 内存、D 盘最大 的环境验证。仅针对全新环境；用户偏好：WSL 内全部用国内镜像、不依赖常开代理、不装 VS Code（编辑器用 Winc 之类直接「打开 WSL 目录」或 SSH）。**不包含「pnpm 固定 10」这一步，pnpm 装最新即可。**

## 约定与执行方式

- `DISTRO=Ubuntu`、`WSL_ROOT=D:\WSL`（空间最大的本地 NTFS 盘；与系统同盘 SSD 最佳）、发行版目录 `D:\WSL\Ubuntu`。
- 代理端口以 Windows 注册表为准（示例 Clash `127.0.0.1:7890`）。
- WSL 内脚本一律用 heredoc 传入，避免从 Windows 侧（Git Bash / Agent）传命令行时引号与 `$变量` 被吞：

```bash
wsl.exe -d Ubuntu -- bash -s <<'EOS'
...
EOS
# root（WSL 内 root 不需要密码）：
wsl.exe -d Ubuntu -u root -- bash -s <<'EOS'
...
EOS
```

⚠️ heredoc 是 stdin：脚本里调用任何 Windows 互操作程序（`reg.exe` 等）必须加 `</dev/null`，否则它会吞掉剩余脚本导致静默中断；`apt-get` / `curl` 随手也加 `</dev/null`。

## 1. Windows 侧检查

```powershell
cmd /c ver   # 需 Windows 11 22H2+（26100 已验证）
Get-CimInstance Win32_OptionalFeature | Where-Object { $_.Name -in 'VirtualMachinePlatform','Microsoft-Windows-Subsystem-Linux' } | Select-Object Name,InstallState   # 全新机 = 2 (Disabled)
Get-CimInstance Win32_ComputerSystem | Select-Object HypervisorPresent   # True = BIOS 虚拟化已开，无需进 BIOS
(Get-LocalGroupMember -Group Administrators).Name                        # 当前账户必须在 Administrators 组
Get-Volume | Where-Object DriveLetter | Select-Object DriveLetter,FileSystem,SizeRemaining  # 选剩余最大的 NTFS 盘
```

普通终端不是 elevated：`wsl --install` 必须用「以管理员身份运行」的 PowerShell（Win+X → 终端(管理员)）。

## 2. `.wslconfig` + WSL 运行时

在 `%USERPROFILE%\.wslconfig` 写入（也见 `scripts/wslconfig.example`；`memory` 取物理内存约 1/4，`swapFile` 放数据盘）：

```ini
[wsl2]
networkingMode=mirrored
dnsTunneling=true
autoProxy=false
firewall=true
memory=8GB
swap=2GB
swapFile=D:\\WSL\\swap.vhdx
```

⚠️ WSL 3.x（2.7.3+）不再识别 `autoMemoryReclaim`、`sparseVhd`，写了会告警；sparse 改用 `wsl --manage <distro> --set-sparse true`。`autoProxy=true` 在主机代理开关时会弹窗要求重启 WSL，所以设 `false`，代理交给第 4 步的 winproxy 脚本实时跟随。

### WSLg HiDPI（Windows 显示缩放不是 100% 时）

WSLg 的 Linux 桌面默认输出缩放是 1x。Windows 设 150% 时，Linux GUI 会按 1x 渲染再被拉伸到 1.5x，文字和图标发糊；GTK3 不支持小数缩放，开启 `WESTON_RDP_FRACTIONAL_HI_DPI_SCALING=true` 也只是把 1x 画面拉伸成 1.5x，不能解决清晰度。

在 `%USERPROFILE%\.wslgconfig` 写入（不是 `.wslconfig`；`.wslconfig` 是 WSL2 全局配置，WSLg 不读其中的 `[system-distro-env]`；也见 `scripts/wslgconfig.example`）：

```ini
[system-distro-env]
WESTON_RDP_HI_DPI_SCALING=true
WESTON_RDP_DEBUG_DESKTOP_SCALING_FACTOR=200
```

- `200` 表示整数 2x：GTK3/WebKitGTK 按 2x 真实渲染，清晰；代价是比 Windows 原生 150% 大 33%。
- 不要同时启用 `WESTON_RDP_FRACTIONAL_HI_DPI_SCALING=true`，否则会回到 1x 拉伸。
- 改完执行 `wsl --shutdown` 重启 WSL 生效；重启后验证：

```sh
grep -E "desktopScaleFactor|scale:" /mnt/wslg/weston.log | tail -5
# 期望看到 scale:2；若仍是 scale:1, clientScale:2.00 说明还在拉伸
```

- 应用侧在 WSLg 2x 下逻辑屏幕变小（2560×1440 物理在 2x 下逻辑只有 1280×720），窗口尺寸应按显示器工作区收敛，避免固定 DIP 尺寸超出屏幕；窗口状态 key 建议按缩放比例区分，避免旧尺寸覆盖新窗口。

```powershell
New-Item -ItemType Directory -Force D:\WSL | Out-Null
wsl --install --no-distribution     # 管理员 PowerShell；启用 VirtualMachinePlatform 并安装商店版 WSL 运行时
# 重启电脑
```

重启后验证：`wsl --version` → WSL 3.x / 内核 6.x / WSLg 1.x；`wsl --status` → 默认版本 2（提示不支持 WSL1 无妨）。

## 3. 把 Ubuntu 装到数据盘（不走 GitHub 在线列表）

`wsl --list --online` 连接 raw.githubusercontent.com 拉清单，国内会失败；**不需要 GitHub 镜像**：Ubuntu 官方 `.wsl` 包在 `releases.ubuntu.com`，清华 TUNA 同步且可达。

1. 经可达的 GitHub 镜像取官方清单里的地址与 SHA256：

```bash
curl -s "https://gh-proxy.com/https://raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json"
# 找 ModernDistributions.Ubuntu[0].Amd64Url.Url 与 .Sha256（例：ubuntu-26.04.1-wsl-amd64.wsl）
```

2. 从清华镜像下载并核对 SHA256（实测 ~30 MB/s，官方源很慢）：

```bash
curl -L -o D:/WSL/ubuntu-26.04.1-wsl-amd64.wsl \
  https://mirrors.tuna.tsinghua.edu.cn/ubuntu-releases/26.04.1/ubuntu-26.04.1-wsl-amd64.wsl
sha256sum D:/WSL/ubuntu-26.04.1-wsl-amd64.wsl    # PowerShell: (Get-FileHash <file> -Algorithm SHA256).Hash
```

3. 安装（普通权限即可；`--from-file/--location/--name` 需 WSL 2.4+/3.x，旧版先 `wsl --update`）：

```powershell
wsl --install --from-file D:\WSL\ubuntu-26.04.1-wsl-amd64.wsl --location D:\WSL\Ubuntu --name Ubuntu --no-launch
wsl -d Ubuntu      # 首次交互：创建 Linux 用户名/密码（小写；记牢密码，sudo 要用）
```

4. 启用 sparse（必须先 `wsl --shutdown`，否则报 VHD 正在使用）：

```powershell
wsl --shutdown
wsl --manage Ubuntu --set-sparse true
wsl -l -v                              # Ubuntu / Stopped / VERSION 2
Get-ChildItem D:\WSL\Ubuntu            # ext4.vhdx 在这里；%LOCALAPPDATA%\Packages\ 下不应再有 vhdx
```

5. 重启 Windows Terminal 才会出现 Ubuntu profile；`D:\WSL\*.wsl` 安装包确认后可删。

## 4. 网络与代理自动跟随

- mirrored 模式下 WSL 的 `127.0.0.1` 就是 Windows 的 `127.0.0.1`。
- Clash TUN 模式会让 Windows DNS 返回 fake-IP（198.18.x.x），WSL 内**不走代理 env 的直连会超时**；目标机不用 TUN 时直连也能通。

把 `scripts/winproxy.sh` 拷到 WSL 的 `~/.config/winproxy.sh`，并在 `~/.profile` 和 `~/.bashrc` 末尾各加一行（注意 `.bashrc` 对非交互提前 return，所以两处都要）：

```sh
[ -f "$HOME/.config/winproxy.sh" ] && . "$HOME/.config/winproxy.sh"
```

脚本在每个新 shell 读一次 Windows 注册表 `ProxyEnable/ProxyServer`：开启则导出 `http_proxy/https_proxy`（含 `no_proxy`），关闭则 unset。开关主机代理**无需重启 WSL**，新 shell 立即生效（旧 shell 执行 `. ~/.config/winproxy.sh`）。

`sudo` 默认清环境：root 执行联网命令前先 `. /home/<user>/.config/winproxy.sh`；并写 `/etc/sudoers.d/00-keep-proxy`（`visudo -cf` 校验）：

```
Defaults env_keep += "http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY"
```

## 5. WSL 内基础软件（root，经清华 APT 源）

```bash
wsl.exe -d Ubuntu -u root -- bash -s <<'EOS'
. /home/<user>/.config/winproxy.sh
export DEBIAN_FRONTEND=noninteractive
cp -n /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/ubuntu.sources.bak
sed -i -e 's#http://archive.ubuntu.com/ubuntu/#https://mirrors.tuna.tsinghua.edu.cn/ubuntu/#g' \
       -e 's#http://security.ubuntu.com/ubuntu/#https://mirrors.tuna.tsinghua.edu.cn/ubuntu/#g' \
       /etc/apt/sources.list.d/ubuntu.sources
printf 'Defaults env_keep += "http_proxy https_proxy HTTP_PROXY HTTPS_PROXY no_proxy NO_PROXY"\n' > /etc/sudoers.d/00-keep-proxy
chmod 440 /etc/sudoers.d/00-keep-proxy
apt-get update -qq </dev/null
apt-get install -y -qq </dev/null build-essential git curl wget xz-utils ca-certificates pkg-config libssl-dev unzip gh \
  libwebkit2gtk-4.1-0 python3-pip python3-venv python3-dev python-is-python3
EOS
```

- `libwebkit2gtk-4.1-0`：mygo 网页窗口的 Linux WebView 运行库（GTK3 自动作为依赖装上，`libgtk-3-0t64`）。
- `gh`：GitHub HTTPS 认证用。`gh auth login` 选 GitHub.com → HTTPS → Yes(authenticate git) → Login with a web browser；WSL 没有浏览器会报 `xdg-open ... not found`，直接在 Windows 浏览器打开 **https://github.com/login/device** 输入终端里的一次性码即可。之后 `git config --global user.name "<name>"`、`user.email "<email>"`。

## 6. 工具链（全部走国内镜像；未注明均为普通用户身份）

先在登录 shell 里执行（确保 `.profile` 生效）：`wsl.exe -d Ubuntu -- bash -ls <<'EOS' ... EOS`。

### Go（最新稳定版，root 装，用户配镜像）

```bash
# root：
. /home/<user>/.config/winproxy.sh
ver=$(curl -s https://go.dev/VERSION?m=text | head -1)        # 如 go1.27.5
curl -sL -o /tmp/go.tgz "https://mirrors.aliyun.com/golang/${ver}.linux-amd64.tar.gz"   # ~14MB/s
# 校验：curl -s 'https://go.dev/dl/?mode=json' 中该文件的 sha256 与 sha256sum /tmp/go.tgz 比对
rm -rf /usr/local/go && tar -C /usr/local -xzf /tmp/go.tgz && rm /tmp/go.tgz
for f in /home/<user>/.profile /home/<user>/.bashrc; do
  grep -q '/usr/local/go/bin' "$f" || printf '\nexport PATH="$PATH:/usr/local/go/bin:$HOME/go/bin"\n' >> "$f"
done
# 用户（登录 shell）：
go env -w GOPROXY=https://goproxy.cn,direct        # 写入 ~/.config/go/env；GOSUMDB 默认即可
```

### Rust（rsproxy 镜像）

```bash
export RUSTUP_DIST_SERVER=https://rsproxy.cn RUSTUP_UPDATE_ROOT=https://rsproxy.cn/rustup
curl --proto '=https' --tlsv1.2 -sSf https://rsproxy.cn/rustup-init.sh | sh -s -- -y --profile default --default-toolchain stable
# ~/.cargo/config.toml 用 scripts/cargo-config.toml（crates-io 换成 rsproxy-sparse）
# 把 RUSTUP_DIST_SERVER / RUSTUP_UPDATE_ROOT 持久化到 ~/.profile 和 ~/.bashrc（以后 rustup update 走镜像）
# 确认 ~/.bashrc 有：[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"（rustup 通常会写入 ~/.profile）
```

### Node.js（当前 LTS）+ npm / pnpm / Bun

```bash
# 找当前 LTS：curl -s https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/index.json 里 lts 非 false 的最新项
# （2026-12 为 v26.15.1 "Lithium"）
# root：下载 + 校验 + 装到 /usr/local/lib/nodejs
V=v26.15.1
curl -sL -o /tmp/node.tar.xz "https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/${V}/node-${V}-linux-x64.tar.xz"
curl -s -o /tmp/SHASUMS256.txt "https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/${V}/SHASUMS256.txt"
( cd /tmp && grep "node-${V}-linux-x64.tar.xz" SHASUMS256.txt | sha256sum -c - )
mkdir -p /usr/local/lib/nodejs && tar -C /usr/local/lib/nodejs -xJf /tmp/node.tar.xz
NODEDIR=/usr/local/lib/nodejs/node-${V}-linux-x64
for b in node npm npx corepack; do [ -e "$NODEDIR/bin/$b" ] && ln -sf "$NODEDIR/bin/$b" /usr/local/bin/$b; done
```

```bash
# 用户（登录 shell）：修 npm 全局权限 + 国内源 + pnpm 最新版 + Bun
mkdir -p ~/.local/bin
npm config set prefix "$HOME/.local"    # node 在 /usr/local（root 所有）；不改则 npm i -g 报 EACCES
npm config set registry https://registry.npmmirror.com
# ~/.profile 默认已有 [ -d "$HOME/.local/bin" ] 时加 PATH；~/.bashrc 若没有则补：
#   if [ -d "$HOME/.local/bin" ] ; then PATH="$HOME/.local/bin:$PATH"; fi
npm install -g pnpm                     # 最新版即可（不固定大版本）
pnpm config set global-bin-dir "$HOME/.local/bin" --global   # 否则 pnpm add -g 报 ERR_PNPM_NO_GLOBAL_BIN_DIR
npm install -g bun                      # 官方 bun.sh/install 要下 GitHub release，国内易 SSL EOF；npm 包自带官方二进制
```

验证：`which pnpm bun` → `/home/<user>/.local/bin/...`；`node -v && pnpm -v && bun --version`（npm 会给 `allowScripts` 警告，不影响）。

### Python / uv

```bash
# 系统 python3 由 apt 装好（python3-pip/venv/dev）；/etc/pip.conf 已配清华源：
#   ~/ 见 scripts/pip.conf → /etc/pip.conf
# uv（经清华 PyPI，wheel 装到 ~/.local/bin）：
python3 -m pip install --user --break-system-packages uv
# ~/.config/uv/uv.toml 用 scripts/uv.toml
# 可选验证：uv python install 3.13（经 gh-proxy 镜像下载 python-build-standalone）
#           uv venv /tmp/t && uv pip install six
```

## 7. 最终验收（新开登录 shell）

```bash
go version && go env GOPROXY
cargo --version && rustc --version && rustup --version
node -v && npm -v && pnpm -v && bun --version
python3 --version && pip --version && uv --version
git --version && gh --version
echo "http_proxy=$http_proxy"     # 主机代理开着时 = http://127.0.0.1:7890；关着时为空
df -h /                           # ~1TB（D 盘 vhdx）
```

冒烟测试（各走一次真实下载）：`go get` 临时模块；`cargo new` + 加个依赖 `cargo fetch`；`uv venv` + `uv pip install six`；`python3 -m venv` + `pip install six`。

## 排错速查

| 现象 | 处理 |
|---|---|
| `wsl --list --online` 报连接重置 / 提取失败 | GitHub 被墙 → 走第 3 步 `--from-file` 离线 `.wsl` |
| `wsl --manage --set-sparse` 报 VHD 正在使用 | 先 `wsl --shutdown` |
| `.wslconfig` 报「键未知」 | WSL 3.x 删除了 `autoMemoryReclaim` / `sparseVhd`，删掉这两行 |
| WSL 直连超时而 Windows 正常 | Clash TUN fake-IP → 用 winproxy 的代理 env，或关 TUN |
| 从 Git Bash / Agent 调 `wsl.exe ... bash -lc '带 $var 的命令'` 变量丢失 | 改用 heredoc `bash -s` |
| heredoc 脚本中途静默结束 | 脚本里的 `reg.exe` 等 Windows 程序吞了 stdin → 加 `</dev/null` |
| `npm i -g` 没权限 EACCES | `npm config set prefix ~/.local`（node 在 root 目录） |
| `pnpm add -g` 报 `ERR_PNPM_NO_GLOBAL_BIN_DIR` | `pnpm config set global-bin-dir ~/.local/bin --global` |
| `gh auth login` 打不开浏览器 | 手动开 https://github.com/login/device 输终端里的一次性码 |
| 非交互 shell 拿不到 PATH / 代理 / cargo | 导出写 `~/.profile` + `~/.bashrc` 两处，非交互用 `bash -lc` / `bash -ls` |
| `uv.toml` 里 `default-index` 报 unknown setting | uv 0.14 用 `[[index]] url=... default=true`（放顶层键之后） |
| GitHub 直连失败（clone / API / release） | 走代理 env；raw 文件可用 `https://gh-proxy.com/https://raw.githubusercontent.com/...` |
| WSLg Linux 窗口字体过小或发糊 | `%USERPROFILE%\.wslgconfig` 写 `[system-distro-env]` 的 `WESTON_RDP_HI_DPI_SCALING=true` + `WESTON_RDP_DEBUG_DESKTOP_SCALING_FACTOR=200`；不要放 `.wslconfig`，不要开 `FRACTIONAL_HI_DPI_SCALING` |
| WSLg 缩放配置改了没生效 | 改的是 `.wslgconfig` 不是 `.wslconfig`；Store 版放 `%USERPROFILE%`，inbox 版放 `C:\ProgramData\Microsoft\WSL\.wslgconfig`；改完需 `wsl --shutdown` |

## 随附文件（scripts/）

- `wslconfig.example` — Windows 侧 `.wslconfig`
- `wslgconfig.example` — Windows 侧 `.wslgconfig`（WSLg HiDPI 2x）
- `winproxy.sh` — WSL 内代理实时跟随脚本
- `cargo-config.toml` — `~/.cargo/config.toml`（rsproxy）
- `uv.toml` — `~/.config/uv/uv.toml`
- `pip.conf` — `/etc/pip.conf`
