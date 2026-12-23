import frappe

from lower_app.controllers.base_controller import BaseController, BaseError


class SalesCart(BaseController):
	def validate(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")  # BAD (the DocType's own controller)
		frappe.db.sql(f"select * from tabX where a = '{self.status}'")  # BROAD (Select)


class SalesCartError(BaseError):
	def run(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")
