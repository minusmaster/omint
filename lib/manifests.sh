# omarchy-mint — emplacements installés et manifestes (partagés par install.sh et
# scripts/omarchy-preflight.sh). Nécessite lib/common.sh (manifest_full) et versions.env.

XTE_TARGET="$OMM_PREFIX/bin/xdg-terminal-exec"
UP_TARGET="$OMM_PREFIX/upstream/${OMARCHY_TAG}"
UP_MANIFEST="$OMM_PREFIX/upstream/${OMARCHY_TAG}.manifest"
OV_MANIFEST="$OMM_PREFIX/omarchy-mint-overlay.manifest"

overlay_manifest() { # $1 racine contenant bin/ libexec/ config/ ; $2 propriétaire forcé (facultatif)
  local r=$1 o=${2:-}
  manifest_full "$r/bin" $o | grep -v ' \./xdg-terminal-exec$' | sed 's# \./# ./bin/#'
  manifest_full "$r/libexec" $o | sed 's# \./# ./libexec/#'
  printf 'd %s %s ./config\n' "$(stat -c %a "$r/config")" "${o:-$(stat -c %U:%G "$r/config")}"
  manifest_full "$r/config" $o | sed 's# \./# ./config/#'
}

user_config_manifest() { # $1 = dossier contenant hypr-omarchy/ et omarchy/
  local d
  for d in hypr-omarchy omarchy; do
    printf 'd %s %s ./%s\n' "$(stat -c %a "$1/$d")" "$(stat -c %U:%G "$1/$d")" "$d"
    manifest_full "$1/$d" | sed "s# \./# ./$d/#"
  done | LC_ALL=C sort
}

expected_user_config_manifest() { # d'après le manifeste de la couche Mint installée
  local owner
  owner="$(id -un):$(id -gn)"
  grep -E '^[dfl] [0-9]+ root:root ([0-9]+ [0-9a-f]+ )?\./config/(hypr-omarchy|omarchy)(/| |$)' "$OV_MANIFEST" |
    sed -e "s# root:root # $owner #" -e 's# \./config/# ./#' | LC_ALL=C sort
}
