#!/bin/bash
# Uploads the model folders to Hugging Face. Sign in first with `hf auth login`.
# usage: publish_models.sh <namespace> <folder holding one folder per model>
set -euo pipefail
namespace=${1:?namespace} staging=${2:?staging folder} hf=${HF:-hf}
for model in "$staging"/*/; do
    "$hf" upload "$namespace/$(basename "$model")" "$model" . --commit-message "Add the model"
done
