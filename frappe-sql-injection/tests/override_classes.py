import frappe

from app_base import AppBase
from lower_app.controllers.base_controller import BaseController


class LeadApp(AppBase):
	def validate(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")  # BAD (named in override_doctype_class)
		frappe.db.sql(f"select * from tabX where a = '{self.status}'")  # BAD (another app's DocType)


class NotADocument(BaseController):
	def run(self):
		frappe.db.sql(f"select * from tabX where a = '{self.remarks}'")
