import frappe
from frappe.utils import cint, cstr, get_time


@frappe.whitelist()
def bad_direct(name):
	return frappe.db.sql(f"select * from tabItem where name = '{name}'")  # BAD


@frappe.whitelist()
def bad_via_helper(customer):
	cond = get_cond(customer)
	return frappe.db.sql("select * from tabX where 1=1 {0}".format(cond))  # BAD (helper)


def get_cond(customer):
	return " and customer = '{0}'".format(customer)


@frappe.whitelist()
def bad_form_dict():
	q = frappe.form_dict.q
	return frappe.db.sql("select * from tabX where a = '%s'" % q)  # BAD


@frappe.whitelist()
def ok_param(name):
	return frappe.db.sql("select * from tabItem where name = %s", name)


@frappe.whitelist()
def ok_escaped(name):
	return frappe.db.sql("select * from tabItem where name = {0}".format(frappe.db.escape(name)))


@frappe.whitelist()
def ok_cint(limit):
	return frappe.db.sql("select * from tabItem limit {0}".format(cint(limit)))


@frappe.whitelist()
def ok_get_time(posting_time):
	return frappe.db.sql(f"select * from tabX where posting_time <= '{get_time(posting_time)}'")


@frappe.whitelist()
def ok_conditions(company=None, status=None):
	conditions = ""
	if company:
		conditions += " and company = %(company)s"
	if status:
		conditions += " and status = %(status)s"
	return frappe.db.sql(f"select * from tabX where 1=1 {conditions}", {"company": company, "status": status})


@frappe.whitelist()
@frappe.validate_and_sanitize_search_inputs
def ok_search(doctype, txt, searchfield, start, page_len, filters):
	return frappe.db.sql(f"select name from tabX where `{searchfield}` like %(txt)s limit {start}, {page_len}", {"txt": txt})


@frappe.whitelist()
@frappe.validate_and_sanitize_search_inputs
def bad_search(doctype, txt, searchfield, start, page_len, filters):
	return frappe.db.sql(f"select name from tabX where name like '%{txt}%'")  # BAD


def not_whitelisted(name):
	return frappe.db.sql(f"select * from tabItem where name = '{name}'")


@frappe.whitelist()
def bad_cstr(name):
	return frappe.db.sql("select * from tabX where a = '{0}'".format(cstr(name)))  # BAD


@frappe.whitelist()
def bad_scrub(name):
	return frappe.db.sql("select * from tabX where a = '{0}'".format(frappe.scrub(name)))  # BAD


@frappe.whitelist()
def bad_form_dict_get():
	return frappe.db.sql("select * from tabX where a = '{0}'".format(frappe.form_dict.get("q")))  # BAD


@frappe.whitelist()
def bad_request_args():
	return frappe.db.sql(f"select * from tabX where a = '{frappe.request.args['q']}'")  # BAD


@frappe.whitelist()
def ok_allowlist(sort_key):
	if sort_key not in ["is_primary_address", "is_shipping_address"]:
		return
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")


@frappe.whitelist()
def ok_allowlist_throw(sort_key):
	if sort_key not in ("is_primary_address", "is_shipping_address"):
		frappe.throw(frappe._("Invalid sort key {0}").format(sort_key))
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")


@frappe.whitelist()
def ok_allowlist_raise(sort_key):
	if sort_key not in {"is_primary_address", "is_shipping_address"}:
		raise ValueError(sort_key)
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")


@frappe.whitelist()
def bad_allowlist_falls_through(sort_key):
	if sort_key not in ["is_primary_address", "is_shipping_address"]:
		frappe.msgprint(frappe._("Invalid sort key"))
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")  # BAD


@frappe.whitelist()
def bad_allowlist_reassigned(sort_key, other):
	if sort_key not in ["is_primary_address", "is_shipping_address"]:
		frappe.throw(frappe._("Invalid sort key"))
	sort_key = other
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")  # BAD


@frappe.whitelist()
def bad_allowlist_other_variable(sort_key, other):
	if other not in ["is_primary_address", "is_shipping_address"]:
		frappe.throw(frappe._("Invalid sort key"))
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")  # BAD


@frappe.whitelist()
def bad_allowlist_not_literal(sort_key, allowed):
	if sort_key not in allowed:
		frappe.throw(frappe._("Invalid sort key"))
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")  # BAD


@frappe.whitelist()
def bad_allowlist_other_branch(sort_key):
	if sort_key in ["is_primary_address", "is_shipping_address"]:
		return
	return frappe.db.sql(f"select name from tabAddress order by `{sort_key}` desc")  # BAD


@frappe.whitelist()
def ok_after_get_meta(doctype):
	date_field = "posting_date" if frappe.get_meta(doctype).has_field("posting_date") else "creation"
	return frappe.db.sql(f"select name from `tab{doctype}` where {date_field} > '2020-01-01'")


@frappe.whitelist()
def bad_reassigned_after_get_meta(doctype, other):
	frappe.get_meta(doctype)
	doctype = other
	return frappe.db.sql(f"select name from `tab{doctype}`")  # BAD


@frappe.whitelist()
def bad_get_meta_in_branch(doctype, check):
	if check:
		frappe.get_meta(doctype)
	return frappe.db.sql(f"select name from `tab{doctype}`")  # BAD
