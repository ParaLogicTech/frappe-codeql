#!/usr/bin/env bash
# Scans a copy of this folder like an app's workflow does and checks that the Link/Select field list is generated and
# read. `codeql test run` can't check this: it gives files in the root a module name, a real scan doesn't.
set -euo pipefail

tests=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT

# laid out like an app: the code in a package, the generated list next to it
mkdir -p "$out/app/sample_app"
cd "$out/app"
cp -r "$tests"/*.py "$tests/doctype" sample_app
rm sample_app/codeql_frappe_field_types.py
find sample_app -type d -exec touch {}/__init__.py \;
python3 "$tests/../generate_field_types.py" . > codeql_frappe_field_types.py

codeql database create "$out/db" --language=python --source-root=.
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionDocumentField.ql" --format=csv --output="$out/strict.csv"
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionBroad.ql" --format=csv --output="$out/broad.csv"

lines=$(grep -rnE '# BROAD \((Link|Select)' --include=*.py sample_app | cut -d: -f1,2)
for line in $lines; do
	alert="\"/${line%%:*}\",\"${line##*:}\","
	if grep -qF "$alert" "$out/strict.csv" || ! grep -qF "$alert" "$out/broad.csv"; then
		echo "$line reads a Link or Select field, so only the broad query should report it"
		exit 1
	fi
done
echo "Field list read: $(echo "$lines" | wc -l) reads reported by the broad query only"
