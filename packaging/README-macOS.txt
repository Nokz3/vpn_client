NOKZ for macOS (unsigned)

Apple Gatekeeper blocks this build because it is not notarized with an
Apple Developer ID. That is expected until NOKZ is signed and notarized.

To open it:

1. Unzip nokz-macos.zip. You should see NOKZ.app — not a file named vpn_client.
2. Drag NOKZ.app to /Applications (or stay in Downloads).
3. If macOS only offers “Move to Trash”:
     System Settings → Privacy & Security → scroll to Security → Open Anyway
   On older macOS: right-click NOKZ.app → Open → Open.
4. Or in Terminal:
     xattr -cr /Applications/NOKZ.app
     open /Applications/NOKZ.app

Do not keep old copies named “vpn_client 2”, “vpn_client 3”, … on the Desktop.
Those are the October 2025 Flutter binary.
