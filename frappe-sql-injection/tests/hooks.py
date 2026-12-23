doc_events = {
	"Customer": {
		"validate": "hook_fns.validate_customer",
		"on_update": ["hook_fns.update_customer", "frappe.some_frappe_hook"],
	},
}

override_doctype_class = {
	"Lead": "override_classes.LeadApp",
}
