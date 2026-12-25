#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Deterministic, idempotent customizer for an OpenONU source checkout.

set -euo pipefail

OPENONU_DIR="${1:-./openonu}"
KERNEL_VER="${2:-6.18}"

if [[ ! -d "$OPENONU_DIR" ]]; then
  echo "[ERROR] OpenONU source directory not found: $OPENONU_DIR" >&2
  exit 1
fi

case "$KERNEL_VER" in
  6.18|7.4) ;;
  *)
    echo "[ERROR] Unsupported kernel version: $KERNEL_VER (expected 6.18 or 7.4)" >&2
    exit 1
    ;;
esac

OPENONU_DIR="$(cd "$OPENONU_DIR" && pwd)"
echo "[INFO] Customizing OpenONU at $OPENONU_DIR (kernel=$KERNEL_VER)"

# ---------------------------------------------------------------------------
# 1. Switch Airoha kernel patchver (6.18 LTS or 7.4)
# ---------------------------------------------------------------------------
AIROHA_MK="$OPENONU_DIR/target/linux/airoha/Makefile"
[[ -f "$AIROHA_MK" ]] || { echo "[ERROR] Missing $AIROHA_MK" >&2; exit 1; }

if [[ "$KERNEL_VER" == "6.18" ]]; then
  [[ -f "$OPENONU_DIR/target/linux/generic/kernel-6.18" ]] || {
    echo "[ERROR] Missing target/linux/generic/kernel-6.18 in OpenONU tree" >&2
    exit 1
  }
  [[ -d "$OPENONU_DIR/target/linux/airoha/patches-6.18" ]] || {
    echo "[ERROR] Missing target/linux/airoha/patches-6.18 in OpenONU tree" >&2
    exit 1
  }
fi

CURRENT_PATCHVER="$(grep -E '^KERNEL_PATCHVER:=' "$AIROHA_MK" | head -n1 | cut -d= -f2 || true)"
if [[ "$CURRENT_PATCHVER" == "$KERNEL_VER" ]]; then
  echo "[SKIP] KERNEL_PATCHVER is already $KERNEL_VER"
elif [[ "$CURRENT_PATCHVER" == "7.4" || "$CURRENT_PATCHVER" == "6.18" ]]; then
  sed -i "s/^KERNEL_PATCHVER:=${CURRENT_PATCHVER}$/KERNEL_PATCHVER:=${KERNEL_VER}/" "$AIROHA_MK"
  echo "[OK]   Switched KERNEL_PATCHVER: $CURRENT_PATCHVER -> $KERNEL_VER"
else
  echo "[ERROR] Unexpected KERNEL_PATCHVER in $AIROHA_MK: '${CURRENT_PATCHVER}'" >&2
  exit 1
fi

grep -q "^KERNEL_PATCHVER:=${KERNEL_VER}$" "$AIROHA_MK" || {
  echo "[ERROR] Failed to verify KERNEL_PATCHVER:=${KERNEL_VER} in $AIROHA_MK" >&2
  exit 1
}

# ---------------------------------------------------------------------------
# 2. Update, patch, and install OpenONU feeds
# ---------------------------------------------------------------------------
(
  cd "$OPENONU_DIR"
  ./scripts/feeds update -a
  python3 scripts/patch-feeds.py --strict
  ./scripts/feeds update -i
  ./scripts/feeds install -a

  # Prevent rust/host bootstrap panic when CI=true on GitHub Actions
  if [[ -f feeds/packages/lang/rust/Makefile ]]; then
    sed -i 's/download-ci-llvm=true/download-ci-llvm=if-unchanged/g' feeds/packages/lang/rust/Makefile
  fi
)

# ---------------------------------------------------------------------------
# 3. Port rtp2httpd & luci-app-rtp2httpd from ImmortalWrt feeds (master)
# ---------------------------------------------------------------------------
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[INFO] Fetching rtp2httpd from immortalwrt/packages (master)..."
git clone --depth=1 --filter=blob:none --sparse --branch master \
  https://github.com/immortalwrt/packages.git "$TMP_DIR/imm-packages"
git -C "$TMP_DIR/imm-packages" sparse-checkout set net/rtp2httpd

echo "[INFO] Fetching luci-app-rtp2httpd from immortalwrt/luci (master)..."
git clone --depth=1 --filter=blob:none --sparse --branch master \
  https://github.com/immortalwrt/luci.git "$TMP_DIR/imm-luci"
git -C "$TMP_DIR/imm-luci" sparse-checkout set applications/luci-app-rtp2httpd

CUSTOM_DIR="$OPENONU_DIR/package/custom"
mkdir -p "$CUSTOM_DIR"

rm -rf "$CUSTOM_DIR/rtp2httpd" "$CUSTOM_DIR/luci-app-rtp2httpd"
cp -a "$TMP_DIR/imm-packages/net/rtp2httpd" "$CUSTOM_DIR/rtp2httpd"
cp -a "$TMP_DIR/imm-luci/applications/luci-app-rtp2httpd" "$CUSTOM_DIR/luci-app-rtp2httpd"

RTP_LUCI_MK="$CUSTOM_DIR/luci-app-rtp2httpd/Makefile"
[[ -f "$RTP_LUCI_MK" ]] || { echo "[ERROR] Missing $RTP_LUCI_MK" >&2; exit 1; }
if grep -q '^include \.\./\.\./luci\.mk$' "$RTP_LUCI_MK"; then
  sed -i 's|^include \.\./\.\./luci\.mk$|include $(TOPDIR)/feeds/luci/luci.mk|' "$RTP_LUCI_MK"
fi
grep -q '^include \$(TOPDIR)/feeds/luci/luci\.mk$' "$RTP_LUCI_MK" || {
  echo "[ERROR] Failed to adapt luci.mk include in $RTP_LUCI_MK" >&2
  exit 1
}

for mk in "$CUSTOM_DIR/rtp2httpd/Makefile" "$CUSTOM_DIR/luci-app-rtp2httpd/Makefile"; do
  [[ -f "$mk" ]] || { echo "[ERROR] Missing Makefile: $mk" >&2; exit 1; }
  grep -q 'BuildPackage' "$mk" || {
    echo "[ERROR] Missing BuildPackage signature in $mk" >&2
    exit 1
  }
done
echo "[OK]   Ported rtp2httpd and luci-app-rtp2httpd into package/custom/"

# ---------------------------------------------------------------------------
# 4. Ensure AdGuardHome & rtp2httpd configs survive sysupgrade
# ---------------------------------------------------------------------------
KEEP_SCRIPT="$OPENONU_DIR/target/linux/airoha/base-files/etc/uci-defaults/99-xg040g-sysupgrade-keep"
if [[ -f "$KEEP_SCRIPT" ]]; then
  if grep -q '# custom-keep-entries' "$KEEP_SCRIPT"; then
    echo "[SKIP] Custom sysupgrade keep entries already present"
  else
    grep -q '^exit 0$' "$KEEP_SCRIPT" || {
      echo "[ERROR] Expected 'exit 0' anchor in $KEEP_SCRIPT" >&2
      exit 1
    }
    python3 - "$KEEP_SCRIPT" << 'PYEOF'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
snippet = (
    "# custom-keep-entries\n"
    "for entry in \\\n"
    "\t/etc/adguardhome \\\n"
    "\t/etc/config/adguardhome \\\n"
    "\t/etc/config/rtp2httpd\n"
    "do\n"
    "\tgrep -Fxq \"$entry\" \"$SYSUPGRADE_CONF\" || echo \"$entry\" >> \"$SYSUPGRADE_CONF\"\n"
    "done\n\n"
)
anchor = "exit 0\n"
if text.count(anchor) != 1:
    raise RuntimeError(f"Expected exactly 1 'exit 0' anchor in {path}")
path.write_text(text.replace(anchor, snippet + anchor, 1), encoding="utf-8")
PYEOF
    echo "[OK]   Added AdGuardHome & rtp2httpd paths to $KEEP_SCRIPT"
  fi
else
  echo "[WARN] Keep script not found, skipping: $KEEP_SCRIPT"
fi

# ---------------------------------------------------------------------------
# 5. Strip U-Boot / TF-A ARTIFACTS in runner workspace (keep uboot-envtools)
# ---------------------------------------------------------------------------
AN7581_MK="$OPENONU_DIR/target/linux/airoha/image/an7581.mk"
[[ -f "$AN7581_MK" ]] || { echo "[ERROR] Missing $AN7581_MK" >&2; exit 1; }
sed -i '/^[[:space:]]*ARTIFACT\//d; /^[[:space:]]*ARTIFACTS[[:space:]]*:=/d' "$AN7581_MK"
echo "[OK]   Stripped U-Boot ARTIFACTS from $AN7581_MK"

echo "[DONE] OpenONU customization complete."
