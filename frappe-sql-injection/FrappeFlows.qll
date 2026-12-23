/** Taint-tracking configurations shared by the Frappe SQL injection queries. */

import python
import codeql.util.Boolean
import semmle.python.dataflow.new.DataFlow
import semmle.python.dataflow.new.TaintTracking
import semmle.python.ApiGraphs
import Frappe

/** Strict tier: request data. */
module RequestConfig implements DataFlow::ConfigSig {
  predicate isSource(DataFlow::Node n) { n instanceof FrappeRequestSource }

  // report each query once, from the nearest source, not again from every caller that passes it on
  predicate isBarrierIn(DataFlow::Node n) { isSource(n) }

  predicate isSink(DataFlow::Node n) { n instanceof FrappeSqlSink }

  predicate isBarrier(DataFlow::Node n) { n instanceof FrappeSanitizer }

  predicate isAdditionalFlowStep(DataFlow::Node pred, DataFlow::Node succ) { frappeTaintStep(pred, succ) }
}

module RequestFlow = TaintTracking::Global<RequestConfig>;

/** Strict tier: fields of the document a controller method or `doc_events` hook works on. */
module DocumentConfig implements DataFlow::StateConfigSig {
  /** Whether the document may belong to another app, where the list of Link and Select fields doesn't apply. */
  class FlowState = Boolean;

  predicate isSource(DataFlow::Node n, FlowState otherApps) {
    n instanceof FrappeDocumentSource and
    if mayBeOtherAppsDocument(n) then otherApps = true else otherApps = false
  }

  predicate isBarrierIn(DataFlow::Node n) { isSource(n, _) }

  predicate isSink(DataFlow::Node n, FlowState otherApps) { n instanceof FrappeSqlSink and exists(otherApps) }

  predicate isBarrier(DataFlow::Node n) {
    n instanceof FrappeSanitizer or isNonFieldAttributeRead(n)
  }

  predicate isBarrier(DataFlow::Node n, FlowState otherApps) {
    isLinkOrSelectFieldRead(n) and otherApps = false
  }

  predicate isAdditionalFlowStep(DataFlow::Node pred, DataFlow::Node succ) { frappeTaintStep(pred, succ) }
}

module DocumentFlow = TaintTracking::GlobalWithState<DocumentConfig>;

/** Values read back from the database. Users may have saved them, in this or another document. */
class FrappeStoredValueSource extends DataFlow::Node {
  FrappeStoredValueSource() {
    (
      this =
        frappe()
            .getMember("db")
            .getMember(["get_value", "get_values", "get_single_value", "get_all", "get_list", "sql", "sql_list"])
            .getACall()
      or
      this =
        frappe()
            .getMember(["get_doc", "get_cached_doc", "get_last_doc", "get_single", "get_cached_value", "get_all",
                  "get_list"])
            .getACall()
    ) and
    not isMetadataRead(this)
  }
}

/**
 * DocTypes that describe other DocTypes. Only developers and System Managers edit them, and frappe checks their
 * names and fieldnames, so reads from them give table and column names, not values users save.
 */
string metadataDocType() { result = ["DocType", "DocField", "Custom Field"] }

/**
 * A read from a metadata DocType: `frappe.get_all("DocField", ...)`, or a raw query on one of their tables only,
 * such as `select parent from tabDocField where ...`.
 */
predicate isMetadataRead(API::CallNode call) {
  [call.getArg(0), call.getArgByName("doctype")].asExpr().(StringLiteral).getText() = metadataDocType() and
  not call = frappe().getMember("db").getMember(["sql", "sql_list"]).getACall()
  or
  call = frappe().getMember("db").getMember(["sql", "sql_list"]).getACall() and
  exists(string query, string table |
    query = [call.getArg(0), call.getArgByName("query")].asExpr().(StringLiteral).getText() and
    table = metadataDocType() and
    query.regexpMatch("(?is).*\\bfrom\\s+`?tab" + table + "`?(\\s.*)?") and
    // no other table: one `tab` and no join or subquery
    count(query.indexOf("tab")) = 1
  )
}

/** Anything reachable through the frappe API: `frappe.x`, `frappe.x.y`, `frappe.get_doc(...).z`, ... */
API::Node frappeApi() {
  result = frappe()
  or
  result = frappeApi().getAMember()
  or
  result = frappeApi().getReturn()
}

/**
 * Broad tier: request data, document fields and stored values, carried through any frappe call (not only the
 * listed pass-through functions). Noisier, so its alerts don't block pull requests; a real one found here should
 * become a model in `Frappe.qll` with a test, so the strict tier catches it from then on.
 */
module BroadConfig implements DataFlow::ConfigSig {
  predicate isSource(DataFlow::Node n) {
    n instanceof FrappeRequestSource or n instanceof FrappeDocumentSource or n instanceof FrappeStoredValueSource
  }

  predicate isBarrierIn(DataFlow::Node n) { isSource(n) }

  predicate isSink(DataFlow::Node n) {
    n instanceof FrappeSqlSink and
    // already reported by the strict tier
    not RequestFlow::flowTo(n) and
    not DocumentFlow::flowTo(n)
  }

  predicate isBarrier(DataFlow::Node n) {
    n instanceof FrappeSanitizer or isNonFieldAttributeRead(n) or isNestedSetBoundRead(n)
  }

  predicate isAdditionalFlowStep(DataFlow::Node pred, DataFlow::Node succ) {
    frappeTaintStep(pred, succ)
    or
    exists(API::CallNode call | call = frappeApi().getACall() |
      (pred = call.getArg(_) or pred = call.getArgByName(_)) and
      succ = call
    )
  }
}

module BroadFlow = TaintTracking::Global<BroadConfig>;

/** How a broad-tier source is described in its alert. */
string sourceDescription(DataFlow::Node n) {
  n instanceof FrappeRequestSource and result = "request data"
  or
  n instanceof FrappeDocumentSource and result = "fields of this document"
  or
  n instanceof FrappeStoredValueSource and result = "a value read from the database"
}
