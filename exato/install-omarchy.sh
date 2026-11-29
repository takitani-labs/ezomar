#!/usr/bin/env bash
set -euo pipefail

# Exige sudo da conta de trabalho; o runner isola o perfil da instalação pessoal.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=exato/runner.sh
. "$SCRIPT_DIR/runner.sh"
exato_run omarchy
