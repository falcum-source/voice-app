#!/bin/bash
# Puts DeepFilterNet 3's two models (DeepFilterNet's repository at the commit build-ios.sh and build-apps.sh use,
# checksums checked) into the given folder: the build workflow's deploy-site job puts them on the site (web/dfn/), where
# the Windows and Android apps fetch the one they need the first time (lib/noise_models_io.dart, which checks the same
# checksums). The iPhone app has them built in.
set -euo pipefail
out="${1:?Usage: fetch-models.sh <folder>}"
commit=7b14b895fe7fc42cab72b4a4c1e49c982bd6404b # as build-ios.sh and build-apps.sh
mkdir -p "$out"
for model in DeepFilterNet3_onnx.tar.gz DeepFilterNet3_ll_onnx.tar.gz; do
  curl -sSfL --connect-timeout 15 --max-time 120 --retry 3 --retry-connrefused -o "$out/$model" "https://raw.githubusercontent.com/Rikorose/DeepFilterNet/$commit/models/$model"
done
cd "$out"
sha256sum -c - <<SUMS
c94d91f70911001c946e0fabb4aa9adc37045f45a03b56008cb0c8244cb63616  DeepFilterNet3_onnx.tar.gz
5998e58e8ba0e09bb76986ef97b84afa065a571ef282d4a1222f341e3251cf3a  DeepFilterNet3_ll_onnx.tar.gz
SUMS
