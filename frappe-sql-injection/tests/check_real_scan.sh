#!/usr/bin/env bash
# Scans a copy of this folder like an app's workflow does and checks that the Link/Select field list is generated,
# read, and not applied to other apps' documents. `codeql test run` can't check this: it gives files in the root a
# module name, a real scan doesn't.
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
sed -i -E 's/"(hook_fns|override_classes)\./"sample_app.\1./' sample_app/hooks.py
sed -i 's/^from app_base /from sample_app.app_base /' sample_app/override_classes.py
python3 "$tests/../generate_field_types.py" . > codeql_frappe_field_types.py

codeql database create "$out/db" --language=python --source-root=.
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionDocumentField.ql" --format=csv --output="$out/strict.csv"
codeql database analyze "$out/db" "$tests/../FrappeSqlInjectionBroad.ql" --format=csv --output="$out/broad.csv"

# prints `file:line` of the lines marked with a comment that matches $1
marked() { grep -rnE "# $1" --include=*.py sample_app | cut -d: -f1,2; }
reported() { grep -qF "\"/${1%%:*}\",\"${1##*:}\"," "$out/$2.csv"; }

own=$(marked 'BROAD \((Link|Select)')
for line in $own; do
	if reported "$line" strict || ! reported "$line" broad; then
		echo "$line reads a Link or Select field, so only the broad query should report it"
		exit 1
	fi
done

other=$(marked "BAD \(another app's DocType")
for line in $other; do
	if ! reported "$line" strict; then
		echo "$line reads a field of another app's DocType, so the strict query should report it"
		exit 1
	fi
done
echo "Field list applied to $(echo "$own" | wc -l) reads, and not to $(echo "$other" | wc -l) reads of other apps' documents"
