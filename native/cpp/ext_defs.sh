# Extended PVAC stack — build fragment sourced by the platform build
# scripts (expects REPO_ROOT to be set).
#
# The app ships BOTH PVAC key profiles in one library: the legacy
# profile (native/vendor/webcli-legacy — the only format the mainnet
# node accepts today) and the extended profile (the synced upstream
# tree below — what the devnet node runs). The extended stack is
# compiled from the same wrapper source with every symbol renamed
# (pvac_* -> pvacx_*, the pvac / pvac_ser / octra namespaces ->
# pvacx / pvacx_ser / octrax, octra_core_* -> octra_core_ext_*) so
# the two stacks link side by side without collisions, and the Dart
# layer routes each privacy operation to the active network's
# profile. EXT_DEFS is meant to be word-split into the compile line.
EXT_DIR="$REPO_ROOT/native/vendor/webcli"
EXT_DEFS="-Dpvac=pvacx -Dpvac_ser=pvacx_ser -Doctra=octrax -DOCTRA_PVAC_PROFILE=\"extended-v2\""
for _fn in $(grep -oE 'pvac_[a-z0-9_]+\(' "$EXT_DIR/pvac/pvac_c_api.h" | tr -d '(' | sort -u); do
  EXT_DEFS="$EXT_DEFS -D$_fn=pvacx_${_fn#pvac_}"
done
for _fn in version health public_snapshot history_snapshot tx_details execute_privacy_operation recommend_fee scan_stealth_inbox import_token free_string; do
  EXT_DEFS="$EXT_DEFS -Doctra_core_$_fn=octra_core_ext_$_fn"
done
unset _fn
