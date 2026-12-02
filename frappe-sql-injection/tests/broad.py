import frappe


@frappe.whitelist()
def stored_value(customer):
	territory = frappe.db.get_value("Customer", customer, "territory")
	return frappe.db.sql(f"select * from tabX where territory = '{territory}'")  # BROAD (stored value)


@frappe.whitelist()
def unlisted_frappe_function(name):
	return frappe.db.sql(f"select * from tabX where a = '{frappe.utils.unlisted_helper(name)}'")  # BROAD


def stored_doc_field(name):
	doc = frappe.get_doc("Customer", name)
	return frappe.db.sql(f"select * from tabX where a = '{doc.customer_name}'")  # BROAD (stored value)


def stored_time(name):
	posting_time = frappe.db.get_value("Stock Ledger Entry", name, "posting_time")
	return frappe.db.sql(f"select * from tabX where posting_time <= '{frappe.utils.get_time(posting_time)}'")


def stored_number():
	limit = frappe.db.get_single_value("System Settings", "page_length")
	return frappe.db.sql("select * from tabX limit {0}".format(frappe.utils.cint(limit)))


@frappe.whitelist()
def ok_event_conditions(filters):
	from frappe.desk.calendar import get_event_conditions

	conditions = get_event_conditions("Appointment", filters)
	return frappe.db.sql(f"select name from tabAppointment where docstatus < 2 {conditions}")


def ok_nested_set_bounds(item_group):
	lft, rgt = frappe.db.get_value("Item Group", item_group, ["lft", "rgt"])
	return frappe.db.sql(f"select name from `tabItem Group` where lft >= {lft} and rgt <= {rgt}")


def ok_nested_set_bounds_dict(warehouse):
	details = frappe.db.get_value("Warehouse", warehouse, ["lft", "rgt"], as_dict=1)
	return frappe.db.sql("select name from tabWarehouse where lft >= %s and rgt <= %s" % (details.lft, details["rgt"]))


def ok_nested_set_bounds_prefixed(cost_center):
	cc_lft, cc_rgt = frappe.get_cached_value("Cost Center", cost_center, ["lft", "rgt"])
	return frappe.db.sql(f"select name from `tabCost Center` where lft >= {cc_lft} and rgt <= {cc_rgt}")


def bad_other_field_of_tree(item_group):
	details = frappe.db.get_value("Item Group", item_group, ["lft", "rgt", "parent_item_group"], as_dict=1)
	return frappe.db.sql(f"select name from tabItem where item_group = '{details.parent_item_group}'")  # BROAD (stored value)
