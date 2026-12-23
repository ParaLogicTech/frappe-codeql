#!/usr/bin/env bash
# Scans this folder like an app's workflow does and checks that the Link/Select field list is read.
# `codeql test run` can't check this: it gives files in the root a module name, a real scan doesn't.
set -euo pipefail

tests=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT

codeql database create "$out/db" --language=python --source-root="$tests"
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionDocumentField.ql" --format=csv --output="$out/strict.csv"
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionBroad.ql" --format=csv --output="$out/broad.csv"

lines=$(grep -nE '# BROAD \((Link|Select)' "$tests/controller.py" | cut -d: -f1)
for line in $lines; do
	if grep -q "\"/controller.py\",\"$line\"," "$out/strict.csv" || ! grep -q "\"/controller.py\",\"$line\"," "$out/broad.csv"; then
		echo "controller.py:$line reads a Link or Select field, so only the broad query should report it"
		exit 1
	fi
done
echo "Field list read: $(echo "$lines" | wc -l) reads reported by the broad query only"
