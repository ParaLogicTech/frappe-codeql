/** Frappe models: where request data enters, SQL sinks, and sanitizers. */

import python
import semmle.python.dataflow.new.DataFlow
import semmle.python.ApiGraphs
import semmle.python.dataflow.new.BarrierGuards
private import semmle.python.dataflow.new.internal.DataFlowDispatch as Dispatch

API::Node frappe() { result = API::moduleImport("frappe") }

/** A decorator `@frappe.whitelist(...)` (or a bare `@whitelist(...)` imported from frappe). */
predicate isWhitelisted(Function f) {
  exists(Expr d | d = f.getADecorator() |
    d = frappe().getMember("whitelist").getACall().asExpr()
    or
    d = frappe().getMember("whitelist").getAValueReachableFromSource().asExpr()
  )
}

predicate hasSanitizedSearchInputs(Function f) {
  f.getADecorator() =
    frappe().getMember("validate_and_sanitize_search_inputs").getAValueReachableFromSource().asExpr()
}

/** Parameters frappe sanitizes before a `validate_and_sanitize_search_inputs` function runs. */
predicate isSanitizedSearchParam(Function f, string name) {
  hasSanitizedSearchInputs(f) and name = ["doctype", "searchfield", "start", "page_len"]
}

/** Request data: whitelisted method parameters, report filters and `frappe.form_dict` / request args. */
class FrappeRequestSource extends DataFlow::Node {
  FrappeRequestSource() {
    exists(Function f, Parameter p |
      p = f.getAnArg() and
      this.(DataFlow::ParameterNode).getParameter() = p and
      not p.getName() = ["self", "cls"] and
      not isSanitizedSearchParam(f, p.getName())
    |
      isWhitelisted(f)
      or
      // script report entry point, called with the report's filters
      f.getName() = "execute" and
      not f.isMethod() and
      f.getEnclosingModule().getFile().getRelativePath().regexpMatch("(.*/)?report/.*")
    )
    or
    // reads from it (`.x`, `.get("x")`, `["x"]`) are followed by taint steps
    this = requestDataRoot().asSource()
  }
}

API::Node requestDataRoot() {
  result = frappe().getMember("form_dict")
  or
  result = frappe().getMember("local").getMember("form_dict")
  or
  result = frappe().getMember("request").getMember(["args", "form", "values", "data", "json", "get_json"])
}

/** Query string argument of the raw SQL methods of `frappe.db`. */
class FrappeSqlSink extends DataFlow::Node {
  FrappeSqlSink() {
    exists(API::CallNode call |
      call = frappe().getMember("db").getMember(["sql", "multisql", "sql_list", "sql_ddl"]).getACall()
    |
      this = call.getArg(0) or this = call.getArgByName("query")
    )
  }
}

/** Results that can't carry SQL: escaped strings, numbers, dates. */
class FrappeSanitizer extends DataFlow::Node {
  FrappeSanitizer() {
    this = frappe().getMember("db").getMember("escape").getACall()
    or
    this = frappe().getMember("utils").getMember(["cint", "flt", "getdate", "get_datetime", "get_time", "get_timedelta"]).getACall()
    or
    this = frappe().getMember(["cint", "flt"]).getACall()
    or
    this = API::moduleImport("frappe").getMember("desk").getMember("search").getMember("sanitize_searchfield").getACall()
    or
    this = API::builtin(["int", "float", "bool", "len"]).getACall()
    or
    // frappe's condition builders escape every value
    this = frappe().getMember("desk").getMember("reportview").getMember(["get_filters_cond", "get_match_cond"]).getACall()
    or
    this = frappe().getMember("desk").getMember("calendar").getMember("get_event_conditions").getACall()
    or
    // checked against fixed values: `if sort_key not in ["a", "b"]: return`
    this instanceof ConstCompareBarrier
    or
    this instanceof AllowlistGuardBarrier
    or
    this instanceof GetMetaBarrier
  }
}

/** A list, tuple or set of literals: `["a", "b"]`. */
private predicate isLiteralCollection(Expr e) {
  (e instanceof List or e instanceof Tuple or e instanceof Set) and
  forall(Expr elt | elt = [e.(List).getAnElt(), e.(Tuple).getAnElt(), e.(Set).getAnElt()] |
    elt instanceof ImmutableLiteral
  )
}

/**
 * A statement after which the code below it doesn't run. frappe isn't in the database, so CodeQL can't see that
 * `frappe.throw` raises.
 */
private predicate endsBlock(Stmt s) {
  s instanceof Return
  or
  s instanceof Raise
  or
  s.(ExprStmt).getValue() = frappe().getMember("throw").getACall().asExpr()
}

/** The versions of a variable that come from an assignment or parameter, looking through tests and joins. */
private EssaVariable assignedVersion(EssaVariable v) {
  result =
    assignedVersion([
        v.getDefinition().(EssaEdgeRefinement).getInput(),
        v.getDefinition().(EssaNodeRefinement).getInput(),
        v.getDefinition().(PhiFunction).getAnInput()
      ])
  or
  not v.getDefinition() instanceof EssaEdgeRefinement and
  not v.getDefinition() instanceof EssaNodeRefinement and
  not v.getDefinition() instanceof PhiFunction and
  result = v
}

/**
 * A use of a variable after `if x not in ["a", "b"]: frappe.throw(...)` (or `raise`/`return`), with no `else` and
 * no new value for `x` in between. `ConstCompareBarrier` only covers `raise`/`return`.
 */
class AllowlistGuardBarrier extends DataFlow::CfgNode {
  AllowlistGuardBarrier() {
    exists(
      If ifStmt, Compare test, Name checked, EssaVariable var, EssaVariable useVar,
      ControlFlowNode testNode
    |
      ifStmt.getTest() = test and
      test.getOp(0) instanceof NotIn and
      test.getLeft() = checked and
      isLiteralCollection(test.getComparator(0)) and
      not exists(ifStmt.getOrelse()) and
      endsBlock(ifStmt.getBody().getLastItem()) and
      var.getASourceUse().getNode() = checked and
      // the value used is the one checked: no assignment in between, only versions CodeQL adds at tests and joins
      forex(EssaVariable origin | origin = assignedVersion(useVar) | origin = assignedVersion(var)) and
      useVar.getASourceUse() = this.getNode() and
      testNode.getNode() = test and
      testNode.strictlyDominates(this.getNode()) and
      not ifStmt.getBody().getAnItem().contains(this.getNode().getNode())
    )
  }
}

/**
 * A use of a variable after `frappe.get_meta(x)`, with no new value for `x` in between. `get_meta` raises unless `x`
 * is an existing DocType, and DocType names can't contain quotes or backticks, so `x` is safe as a table name.
 */
class GetMetaBarrier extends DataFlow::CfgNode {
  GetMetaBarrier() {
    exists(API::CallNode call, Name arg, EssaVariable var, EssaVariable useVar |
      call = frappe().getMember("get_meta").getACall() and
      call.getArg(0).asExpr() = arg and
      var.getASourceUse().getNode() = arg and
      forex(EssaVariable origin | origin = assignedVersion(useVar) | origin = assignedVersion(var)) and
      useVar.getASourceUse() = this.getNode() and
      call.asCfgNode().strictlyDominates(this.getNode())
    )
  }
}

/**
 * frappe functions that return their argument's text or contents unchanged enough to keep it unsafe.
 * frappe isn't in the database, so without these steps taint stops at any frappe call.
 */
API::Node passThroughFunction() {
  result = frappe().getMember(["_dict", "as_unicode", "safe_decode", "scrub", "unscrub", "parse_json", "_"])
  or
  result = frappe().getMember("utils").getMember(["cstr", "strip", "strip_html", "strip_html_tags", "parse_json", "cast"])
  or
  result = frappe().getMember("utils").getMember("data").getMember(["cstr", "strip", "strip_html", "cast"])
}

/** Taint steps for frappe: pass-through functions, and attribute reads (`filters.party`) on a tainted `_dict`. */
predicate frappeTaintStep(DataFlow::Node pred, DataFlow::Node succ) {
  exists(API::CallNode call | call = passThroughFunction().getACall() |
    pred = call.getArg(_) and succ = call
  )
  or
  exists(DataFlow::AttrRead r | pred = r.getObject() and succ = r)
}

/**
 * Base classes of DocType controllers. Only the scanned app is in the database, so a class from a lower app
 * can't be followed up to `Document` and has to be recognised here.
 */
API::Node documentClass() {
  result = frappe().getMember("model").getMember("document").getMember("Document")
  or
  result = frappe().getMember("utils").getMember("nestedset").getMember("NestedSet")
  or
  result = frappe().getMember("utils").getMember("status_updater").getMember("StatusUpdater")
  or
  result = frappe().getMember("website").getMember("website_generator").getMember("WebsiteGenerator")
  or
  result = lowerAppDocTypeController()
}

/**
 * A DocType controller imported from another app, e.g. `from crm.crm.doctype.sales_person.sales_person import
 * SalesPerson`: a class in a DocType's own module, named after the DocType's folder. Other classes in that module,
 * such as error classes, don't match the name.
 */
API::Node lowerAppDocTypeController() {
  exists(string mod, string folder, string cls |
    result = importedModule(mod, 5).getMember(cls) and
    folder = mod.regexpCapture("(.+\\.)?doctype\\.(\\w+)\\.(\\w+)", 2) and
    folder = mod.regexpCapture("(.+\\.)?doctype\\.(\\w+)\\.(\\w+)", 3) and
    cls.toLowerCase() = folder.replaceAll("_", "")
  )
}

/**
 * A module reached from an import, with its dotted path of `depth` parts (`crm.crm.doctype.lead.lead` is 5).
 * The API graph has a node per top-level module only; deeper modules are members of their parent.
 */
private API::Node importedModule(string path, int depth) {
  depth = 1 and result = API::moduleImport(path) and not path.matches("%.%")
  or
  exists(string parent, string name |
    depth in [2 .. 5] and
    result = importedModule(parent, depth - 1).getMember(name) and
    path = parent + "." + name
  )
}

/** A DocType's own controller: a class in `<x>/doctype/<dt>/<dt>.py` named after the DocType's folder. */
predicate isOwnDocTypeController(Class c) {
  exists(string mod, string folder |
    mod = c.getEnclosingModule().getName() and
    folder = mod.regexpCapture("(.+\\.)?doctype\\.(\\w+)\\.(\\w+)", 2) and
    folder = mod.regexpCapture("(.+\\.)?doctype\\.(\\w+)\\.(\\w+)", 3) and
    c.getName().toLowerCase() = folder.replaceAll("_", "")
  )
}

/** A class named in an app's `override_doctype_class` hook, e.g. `"Lead": "app.overrides.lead_hooks.LeadApp"`. */
predicate isDocTypeClassOverride(Class c) {
  exists(AssignStmt a, StringLiteral s |
    a.getEnclosingModule().getName().regexpMatch("(.*\\.)?hooks") and
    a.getATarget().(Name).getId() = "override_doctype_class" and
    s.getParentNode+() = a.getValue() and
    c.getScope() instanceof Module and
    s.getText() = c.getEnclosingModule().getName() + "." + c.getName()
  )
}

/**
 * A DocType controller. Only the scanned app is in the database, so a controller that extends another app's class
 * can't always be followed up to `Document`. It's a class that extends a known document class, a DocType's own
 * controller, a class that overrides one, or a class of the same app that any of these extend.
 */
class DocumentController extends Class {
  DocumentController() {
    this.getParent() = documentClass().getASubclass+().asSource().asExpr()
    or
    exists(Class c | isOwnDocTypeController(c) or isDocTypeClassOverride(c) |
      this = Dispatch::getADirectSuperclass*(c)
    )
  }
}

/** A function listed in an app's `doc_events` hook, e.g. `"validate": "app.module.function"`. */
predicate isDocEventHook(Function f) {
  exists(AssignStmt a, StringLiteral s |
    a.getEnclosingModule().getName().regexpMatch("(.*\\.)?hooks") and
    a.getATarget().(Name).getId() = "doc_events" and
    s.getParentNode+() = a.getValue() and
    f.getScope() instanceof Module and
    s.getText() = f.getEnclosingModule().getName() + "." + f.getName()
  )
}

/**
 * A document passed to code that reads its fields: `self` in DocType controller methods, and the first parameter
 * (`doc`) of `doc_events` hook functions. Users save field values through the form or the REST API, so they're as
 * unsafe as request data. Field reads (`doc.x`, `doc.get("x")`, child rows) are followed by taint steps, also when
 * the document is passed on to another function.
 */
class FrappeDocumentSource extends DataFlow::ParameterNode {
  FrappeDocumentSource() {
    exists(Function f | this.getParameter() = f.getArg(0) |
      f.getScope() instanceof DocumentController and
      not f.getADecorator().(Name).getId() = ["staticmethod", "classmethod"]
      or
      isDocEventHook(f)
    )
  }
}

/**
 * A document whose DocType may belong to another app: `self` in a class named in `override_doctype_class` or in a
 * class of the app that it extends, and `doc` in a `doc_events` hook function. The app's list of Link and Select
 * fields doesn't cover its fields: a field that is a Link in the app's own DocTypes can be free text in this one.
 */
predicate mayBeOtherAppsDocument(FrappeDocumentSource n) {
  exists(Function f | n.getParameter() = f.getArg(0) |
    exists(Class c | isDocTypeClassOverride(c) | f.getScope() = Dispatch::getADirectSuperclass*(c))
    or
    isDocEventHook(f)
  )
}

/** Attributes of a document that aren't values a user can save. */
string nonFieldAttribute() { result = ["doctype", "meta", "flags", "docstatus", "idx", "_doc_before_save"] }

/** A read of a document's non-field attribute, such as `` `tab{self.doctype}` ``. */
predicate isNonFieldAttributeRead(DataFlow::Node n) {
  n.(DataFlow::AttrRead).getAttributeName() = nonFieldAttribute()
}

/**
 * A read of a tree record's `lft` or `rgt`: integers frappe's nested set code sets, not values users save.
 * Covers variables named `lft`, `rgt` or ending in `_lft`/`_rgt` (`lft, rgt = frappe.db.get_value(...)`), and
 * `details.lft` / `details["rgt"]`.
 */
predicate isNestedSetBoundRead(DataFlow::Node n) {
  n.asExpr().(Name).getId().regexpMatch("(\\w+_)?(lft|rgt)")
  or
  n.(DataFlow::AttrRead).getAttributeName() = ["lft", "rgt"]
  or
  n.asExpr().(Subscript).getIndex().(StringLiteral).getText() = ["lft", "rgt"]
}

/**
 * A fieldname that is a Link, Dynamic Link or Select field in every DocType of the app, as listed in the generated
 * `codeql_frappe_field_types.py` (see `generate_field_types.py`).
 */
string linkOrSelectField() {
  exists(AssignStmt a, StringLiteral s |
    // By file name: in a real scan the file is in the app's root, where it has no module name
    a.getLocation().getFile().getBaseName() = "codeql_frappe_field_types.py" and
    a.getATarget().(Name).getId() = "LINK_OR_SELECT_FIELDS" and
    s.getParentNode() = a.getValue() and
    result = s.getText()
  )
}

/**
 * A read of a Link or Select field: `doc.<field>` or `doc.get("<field>")`. frappe checks these on save (a Link must
 * name an existing record, a Select must be one of its options), but not fully: Select values are checked only
 * after `validate`/`before_save` run, and record names may contain quotes. So the strict tier leaves them to the
 * broad one.
 */
predicate isLinkOrSelectFieldRead(DataFlow::Node n) {
  n.(DataFlow::AttrRead).getAttributeName() = linkOrSelectField()
  or
  exists(DataFlow::MethodCallNode c | c = n |
    c.getMethodName() = "get" and
    c.getArg(0).asExpr().(StringLiteral).getText() = linkOrSelectField()
  )
}
