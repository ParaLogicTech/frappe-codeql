import frappe

from lower_app.controllers.base_controller import BaseController


class AppBase(BaseController):
	def set_remarks(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")  # BAD (an override extends this class)
		frappe.db.sql(f"select * from tabX where a = '{self.status}'")  # BAD (another app's DocType)


class UnusedBase(BaseController):
	def set_remarks(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")
