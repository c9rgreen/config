// Firefox applies these at every startup, overriding changes made in Settings.
// install.fish joins this file and user-local.js (ignored by git) into the
// user.js of each Firefox and Firefox Developer Edition profile.

// Vertical tabs in the sidebar
user_pref("sidebar.revamp", true);
user_pref("sidebar.verticalTabs", true);

// Read chrome/userChrome.css (Cyclotron for DevTools). Symlinked as the
// profile's chrome folder.
user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);

// Let unsigned add-ons install, so the Cyclotron theme loads from
// cyclotron/ through the profile's extensions/cyclotron@theme.local file.
// Developer Edition honors this; release Firefox ignores it.
user_pref("xpinstall.signatures.required", false);
