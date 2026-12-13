#!/bin/bash
# Only send public dependency names and versions.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .local
cargo metadata --format-version 1 --locked --offline | jq '{queries:[.packages[]|select(.source!=null)|{package:{ecosystem:"crates.io",name:.name},version:.version}]}' > .local/audit-query.json
curl --fail --silent --show-error --max-time 45 -H 'Content-Type: application/json' \
 --data-binary @.local/audit-query.json https://api.osv.dev/v1/querybatch > .local/audit-result.json
jq -e '.results|length==3 and all(.[];(.vulns // [])|length==0)' .local/audit-result.json
curl -fsSL --max-time 30 'https://api.github.com/repos/ggml-org/whisper.cpp/security-advisories?per_page=100' > .local/whisper-advisories.json
jq '.[] | [.ghsa_id,.severity,.vulnerabilities[].patched_versions]' .local/whisper-advisories.json
