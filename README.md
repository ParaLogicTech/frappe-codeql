# Frappe CodeQL queries

CodeQL queries for Frappe apps, shared by ParaLogic's frappe fork, CRM, ERPNext fork and the apps built on them.

## frappe-sql-injection

Follows request data and document fields into `frappe.db.sql` and its siblings, and reports query strings built
from them without escaping.

- `FrappeSqlInjection.ql`: whitelisted method parameters, report `execute(filters)`, `frappe.form_dict` and request
  args. High severity.
- `FrappeSqlInjectionDocumentField.ql`: `self` in DocType controllers and the `doc` of `doc_events` hooks. High
  severity.
- `FrappeSqlInjectionBroad.ql`: also stored values and Link/Select fields, through any frappe call. Medium
  severity, noisier; triage its alerts and turn real ones into models in `Frappe.qll`.

A scan only contains the app being scanned, so frappe and the app's other dependencies are modelled in `Frappe.qll`:
their sanitizers, pass-through functions and controller base classes. DocType controllers are recognised even when
they extend another app's class: a class named after its DocType's folder, a class named in `override_doctype_class`,
the classes of the same app that these extend, and classes that extend a controller imported from another app's
DocType module.

## Using it in an app

`.github/codeql/codeql-config.yml`:

```yaml
name: CodeQL config

queries:
  - uses: ParaLogicTech/frappe-codeql/frappe-sql-injection@main

paths-ignore:
  - "**/test_*.py"
```

The queries read the app's Link and Select fieldnames from a module generated before the scan, since CodeQL's
database doesn't include DocType JSON. The list doesn't apply where the document's DocType may be another app's: in
classes in `override_doctype_class`, the app's classes they extend, and `doc_events` functions. Their fields all count
as free text. In the workflow, before `codeql-action/init`:

```yaml
- name: List Link and Select fields
  run: |
    curl -sSfL -o "$RUNNER_TEMP/generate_field_types.py" \
      https://raw.githubusercontent.com/ParaLogicTech/frappe-codeql/main/frappe-sql-injection/generate_field_types.py
    python3 "$RUNNER_TEMP/generate_field_types.py" . > codeql_frappe_field_types.py
```

and add `/codeql_frappe_field_types.py` to the app's `.gitignore`.

## Scanning an app locally

The CodeQL CLI needs the queries on disk, so clone this repo once (e.g. next to the bench) and `git pull` to update.
With the [CodeQL CLI](https://github.com/github/codeql-action/releases) at the version the workflows pin, from the
app's folder:

```
python3 ../frappe-codeql/frappe-sql-injection/generate_field_types.py . > codeql_frappe_field_types.py
codeql database create /tmp/app-db --language=python --source-root=. --overwrite
rm codeql_frappe_field_types.py
codeql database analyze /tmp/app-db ../frappe-codeql/frappe-sql-injection --format=sarif-latest --output=app.sarif
```

Unlike CI, a local scan doesn't apply `paths-ignore`: ignore results in `test_*.py` files.

## Tests

```
codeql test run frappe-sql-injection/tests
frappe-sql-injection/tests/check_real_scan.sh
```

The second one generates the Link and Select field list and builds a database the way the apps' workflows do, and checks
that the list is read, which `codeql test run` can't show.

`--learn` rewrites the `.expected` files; check the `#select` rows against the `# BAD` / `# BROAD` markers in the
test files. The test folder must stay named `tests/`, so Semgrep's default ignore skips its deliberately vulnerable
files.
