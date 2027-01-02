// Runs in Safari's page, only to read its title and what is selected.
var Page = function() {};
Page.prototype = {
	run: function(a) {
		a.completionFunction({ title: document.title, url: document.URL, selection: String(window.getSelection()) });
	}
};
var ExtensionPreprocessingJS = new Page();
