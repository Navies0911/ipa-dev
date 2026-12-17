#!/usr/bin/env bash
# Downloads pinned KaTeX (JS + CSS + woff2 fonts) and Mermaid minified bundles
# into LobeChamber/Resources/WebAssets/ for 100% offline rendering inside WKWebView.
# Pass --strict to exit non-zero if a download fails; otherwise exits 0 with a marker
# so the iOS build never breaks on a transient CDN outage.

set -uo pipefail

STRICT=0
if [[ "${1:-}" == "--strict" ]]; then
  STRICT=1
fi

KATEX_VERSION="0.16.22"
MERMAID_VERSION="12.4.1"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${ROOT_DIR}/LobeChamber/Resources/WebAssets"
FONTS_DIR="${OUT_DIR}/fonts"
MARKER_FILE="${OUT_DIR}/.assets-status"

mkdir -p "${OUT_DIR}" "${FONTS_DIR}"

fetch_with_fallback() {
  local rel_path="$1"
  local dest="$2"
  local urls=(
    "https://cdn.jsdelivr.net/npm/${rel_path}"
    "https://unpkg.com/${rel_path}"
  )
  for url in "${urls[@]}"; do
    if curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 60 "${url}" -o "${dest}.tmp"; then
      if [[ -s "${dest}.tmp" ]]; then
        mv "${dest}.tmp" "${dest}"
        return 0
      fi
    fi
    rm -f "${dest}.tmp"
  done
  return 1
}

FAILURES=0

echo "Fetching KaTeX ${KATEX_VERSION}..."
if ! fetch_with_fallback "katex@${KATEX_VERSION}/dist/katex.min.js" "${OUT_DIR}/katex.min.js"; then
  echo "WARN: failed to fetch katex.min.js"
  FAILURES=$((FAILURES + 1))
fi

if ! fetch_with_fallback "katex@${KATEX_VERSION}/dist/katex.min.css" "${OUT_DIR}/katex.min.css"; then
  echo "WARN: failed to fetch katex.min.css"
  FAILURES=$((FAILURES + 1))
fi

if ! fetch_with_fallback "katex@${KATEX_VERSION}/dist/contrib/auto-render.min.js" "${OUT_DIR}/auto-render.min.js"; then
  echo "WARN: failed to fetch auto-render.min.js"
  FAILURES=$((FAILURES + 1))
fi

if [[ -f "${OUT_DIR}/katex.min.css" ]]; then
  echo "Fetching KaTeX ${KATEX_VERSION} woff2 fonts..."
  FONT_NAMES="$(grep -oE 'fonts/KaTeX_[A-Za-z0-9_-]+\.woff2' "${OUT_DIR}/katex.min.css" | sort -u || true)"
  FONT_COUNT=0
  for font_rel in ${FONT_NAMES}; do
    font_file="$(basename "${font_rel}")"
    if fetch_with_fallback "katex@${KATEX_VERSION}/dist/${font_rel}" "${FONTS_DIR}/${font_file}"; then
      FONT_COUNT=$((FONT_COUNT + 1))
    else
      echo "WARN: failed to fetch ${font_file}"
      FAILURES=$((FAILURES + 1))
    fi
  done
  echo "Fetched ${FONT_COUNT} KaTeX woff2 font files."
fi

echo "Fetching Mermaid ${MERMAID_VERSION}..."
if ! fetch_with_fallback "mermaid@${MERMAID_VERSION}/dist/mermaid.min.js" "${OUT_DIR}/mermaid.min.js"; then
  echo "WARN: failed to fetch mermaid.min.js"
  FAILURES=$((FAILURES + 1))
fi

if [[ "${FAILURES}" -eq 0 ]]; then
  cat > "${MARKER_FILE}" <<EOF
status=ok
katex=${KATEX_VERSION}
mermaid=${MERMAID_VERSION}
EOF
  echo "All offline web assets downloaded successfully into ${OUT_DIR}."
  exit 0
else
  cat > "${MARKER_FILE}" <<EOF
status=partial
failures=${FAILURES}
katex=${KATEX_VERSION}
mermaid=${MERMAID_VERSION}
EOF
  echo "WARN: ${FAILURES} asset(s) failed to download. Recorded status=partial in ${MARKER_FILE}."
  if [[ "${STRICT}" -eq 1 ]]; then
    exit 1
  fi
  exit 0
fi
