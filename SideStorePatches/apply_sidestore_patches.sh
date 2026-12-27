#!/usr/bin/env bash
set -euo pipefail

# Clones exact LiveContainer/SideStore@6c257acf + submodules (SideSign@752d1ef6)
# and applies our source-level memory entitlement retention & tiered fallback patches.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_DIR="${1:-SideStore-patched}"
SIDESTORE_COMMIT="6c257acf15ef95a47759aaf4ff73819d5305d03a"
EXPECTED_SIDESIGN_COMMIT="752d1ef602aa792a432ffa1e71646dc1ecf7363c"
EXPECTED_MINIMUXER_COMMIT="f7799c48a95a09ec4c94a8df58b0a55e0d8bb2bb"

rm -rf "$TARGET_DIR"
mkdir -p "$TARGET_DIR"

echo "==> Cloning LiveContainer/SideStore @ $SIDESTORE_COMMIT"
git -C "$TARGET_DIR" init -q
git -C "$TARGET_DIR" remote add origin https://github.com/LiveContainer/SideStore.git
git -C "$TARGET_DIR" fetch --depth=1 origin "$SIDESTORE_COMMIT"
git -C "$TARGET_DIR" checkout -q FETCH_HEAD

echo "==> Initializing submodules (shallow)"
git -C "$TARGET_DIR" submodule update --init --recursive --depth=1

ACTUAL_SIDESIGN="$(git -C "$TARGET_DIR/Dependencies/SideSign" rev-parse HEAD)"
echo "==> SideSign HEAD: $ACTUAL_SIDESIGN"
if [ "$ACTUAL_SIDESIGN" != "$EXPECTED_SIDESIGN_COMMIT" ]; then
  echo "ERROR: Expected SideSign commit $EXPECTED_SIDESIGN_COMMIT, got $ACTUAL_SIDESIGN" >&2
  exit 1
fi

echo "==> Applying SideSign memory entitlement retention patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply --check "$SCRIPT_DIR/sidesign-752d1ef6-keep-memory-entitlements.patch"
git -C "$TARGET_DIR/Dependencies/SideSign" apply "$SCRIPT_DIR/sidesign-752d1ef6-keep-memory-entitlements.patch"

ACTUAL_MINIMUXER="$(git -C "$TARGET_DIR/Dependencies/minimuxer" rev-parse HEAD)"
echo "==> minimuxer HEAD: $ACTUAL_MINIMUXER"
if [ "$ACTUAL_MINIMUXER" != "$EXPECTED_MINIMUXER_COMMIT" ]; then
  echo "ERROR: Expected minimuxer commit $EXPECTED_MINIMUXER_COMMIT, got $ACTUAL_MINIMUXER" >&2
  exit 1
fi

echo "==> Applying minimuxer dual-stack IPv6 + 10.7.0.1 loopback patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-dualstack-loopback.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-dualstack-loopback.patch"

echo "==> Applying minimuxer Wi-Fi-or-utun network check patch (cellular + Shadowrocket loopback)"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-wifi-utun.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-wifi-utun.patch"

echo "==> Applying minimuxer direct-local (loopback-free) patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-direct-local.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-direct-local.patch"

echo "==> Applying minimuxer direct-local zh41 fix patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply --check "$SCRIPT_DIR/minimuxer-f7799c48-direct-local-zh41.patch"
git -C "$TARGET_DIR/Dependencies/minimuxer" apply "$SCRIPT_DIR/minimuxer-f7799c48-direct-local-zh41.patch"

echo "==> Applying SideStore tiered portal fallback & preservation patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-memory-entitlement-fallback.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-memory-entitlement-fallback.patch"

echo "==> Applying SideStore one-tap refreshall deeplink patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-refreshall-deeplink.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-refreshall-deeplink.patch"

echo "==> Applying SideStore zh-Hans SwiftUI localization helper patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-swiftui.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-zh-hans-swiftui.patch"
echo "==> Applying SideStore direct-local toggle patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-direct-local.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-direct-local.patch"

echo "==> Applying SideStore direct-local zh41 diagnostics patch"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-044bd72a-direct-local-zh41.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-044bd72a-direct-local-zh41.patch"

echo "==> Applying SideStore upstream cert serial fixes (SideStore/SideStore 3078460 + a6cb0e7, 2026-12-26)"
git -C "$TARGET_DIR" apply --check "$SCRIPT_DIR/sidestore-6c257acf-cert-serial-fixes.patch"
git -C "$TARGET_DIR" apply "$SCRIPT_DIR/sidestore-6c257acf-cert-serial-fixes.patch"
echo "==> Applying SideStore widget zh-Hans replacements"
python3 - "$TARGET_DIR" <<'PYEOF'
import sys, os
root = sys.argv[1]
def sub(rel, pairs):
    p = os.path.join(root, rel)
    s = open(p, encoding='utf-8').read()
    for a, b in pairs:
        assert a in s, (rel, a)
        s = s.replace(a, b)
    open(p, 'w', encoding='utf-8').write(s)
sub('AltWidget/Widgets/AppDetailWidget.swift', [
 ('.configurationDisplayName("App Status")', '.configurationDisplayName("应用签名状态")'),
 ('.description("View remaining days until your sideloaded apps expire. Tap the countdown timer to refresh them in the background.")', '.description("查看侧载应用的签名剩余天数。点按倒计时可在后台刷新续期。")'),
 ('case ..<0: return Text("Expired")', 'case ..<0: return Text("已过期")'),
 ('case 1: return Text("1 day")', 'case 1: return Text("1 天")'),
 ('default: return Text("\\(daysRemaining) days")', 'default: return Text("\\(daysRemaining) 天")'),
 ('Text("Expires in\\n")', 'Text("签名还剩\\n")'),
 ('Text("Open SideStore")', 'Text("打开 SideStore")'),
 ('Text("Launch app to update widget")', 'Text("打开应用以更新小组件")'),
])
sub('AltWidget/Widgets/ActiveAppsWidget.swift', [
 ('.configurationDisplayName("Active Apps")', '.configurationDisplayName("已激活应用")'),
 ('.description("View remaining days until your active apps expire. Tap the countdown timers to refresh them in the background.")', '.description("查看已激活应用的签名剩余天数。点按倒计时可在后台刷新续期。")'),
 ('.description("Requires iOS 17 or later.")', '.description("需要 iOS 17 或更高版本。")'),
 ('Text("Expired")', 'Text("已过期")'),
 ('Text("Expires in \\(daysRemaining) ") + (daysRemaining == 1 ? Text("day") : Text("days"))', 'Text("还剩 \\(daysRemaining) 天")'),
 ('Text("Open SideStore")', 'Text("打开 SideStore")'),
 ('Text("Launch app to update widget")', 'Text("打开应用以更新小组件")'),
])
sub('AltWidget/Widgets/LockScreenWidget.swift', [
 ('.configurationDisplayName("AltWidget (Text)")', '.configurationDisplayName("签名倒计时（文字）")'),
 ('.configurationDisplayName("AltWidget (Icon)")', '.configurationDisplayName("签名倒计时（图标）")'),
 ('.description("View remaining days until SideStore expires.")', '.description("查看 SideStore 签名的剩余天数。")'),
 ('.description("Requires iOS 16 or later.")', '.description("需要 iOS 16 或更高版本。")'),
 ('Text("DAYS")', 'Text("天")'),
 ('Text("Expired")', 'Text("已过期")'),
])
print("widget zh replacements ok")
PYEOF

echo "==> Applying SideStore zh3 missing-translation replacements"
python3 - "$TARGET_DIR" <<'PYEOF'
import sys, os
root = sys.argv[1]
def sub(rel, pairs):
    p = os.path.join(root, rel)
    s = open(p, encoding='utf-8').read()
    for a, b in pairs:
        assert a in s, (rel, a)
        s = s.replace(a, b)
    open(p, 'w', encoding='utf-8').write(s)
sub('AltStore/App IDs/AppIDsViewController.swift', [
    ('Each app and app extension installed with SideStore must register an App ID with Apple. Apple limits non-developer Apple IDs to 10 App IDs at a time.', '使用 SideStore 安装的每个 App 和扩展都需要在苹果处注册一个 App ID。非开发者账号同时最多只能有 10 个 App ID。'),
    ("**App IDs can't be deleted**, but they do expire after one week. SideStore will automatically renew App IDs for all active apps once they've expired.", '**App ID 不能删除**，但一周后会过期。过期后，SideStore 会自动为所有活跃的 App 续期 App ID。'),
    ('Each app and app extension installed with SideStore must register an App ID with Apple.', '使用 SideStore 安装的每个 App 和扩展都需要在苹果处注册一个 App ID。'),
    ('App IDs for paid developer accounts never expire, and there is no limit to how many you can create.', '付费开发者账号的 App ID 永不过期，数量也没有上限。'),
])
sub('AltStore/Settings/SettingsViewController.swift', [
    ('Opt in for beta testing to receive regular updates and early previews of upcoming releases.', '加入 Beta 测试即可定期收到更新，并抢先体验即将发布的版本。'),
    ('Please note that these builds are experimental and may be unstable or break unexpectedly.', '请注意，这些构建是实验性的，可能不稳定或意外崩溃。'),
])
sub('SideStore/Views/Settings/Advanced/Anisette/AnisetteDataView.swift', [
    ('This will restore the client headers to the default recommended values.', '这会把客户端标头恢复为默认推荐值。'),
])
sub('SideStore/Views/Settings/Advanced/UserCustomizations/ThemePickerView.swift', [
    ('Text("v0.6.0 • Installed")', 'Text("v0.6.0 • 已安装")'),
])
print("zh3 replacements ok")
PYEOF

echo "==> Verifying applied diffs"
git -C "$TARGET_DIR/Dependencies/SideSign" diff --stat
git -C "$TARGET_DIR" diff --stat

echo "==> SideStore patched successfully at $TARGET_DIR"
