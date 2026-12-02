# CapZero Auth for iOS

Sign a customer in using their system browser, return to the installed app through a verified HTTPS link, and fetch the customer identity from your own protected API.

## Connect the application

1. Create a workspace, finish MFA and install CapZero Auth. In Applications, register a development application with your HTTPS API resource, such as `https://api.example.com/api/me`. Use a callback you control for initial registration. Copy the issued hostname and client ID.
2. On that installation set the callback to `https://<issued-host>/app/callback` using `customer_app_set` with the current version, existing access rule, API resource and return addresses consisting of that one URL. Use the same HTTPS URL for the sign-out return when issuing the resource-server credential. Sign in and sign out use separate browser requests and both return to the same registered path.
3. Under the application’s phone-app settings, register the iOS team and bundle ID and/or Android package and SHA-256 signing fingerprints. Set each return path to `/app/callback`. On iOS enable browser sign-in, and add both `applinks:<issued-host>` and `webcredentials:<issued-host>` to the app’s associated domains. Check `/.well-known/apple-app-site-association` or `/.well-known/assetlinks.json` on the issued hostname. Allow time for the OS to verify the association.
4. Deploy the [public Express resource server](https://github.com/Upved-org/capzero-auth-express) at the registered HTTPS resource. Configure its issuer, client ID, API resource and server credential. Use an API reachable from your device. Only the API service holds this credential. Its `GET /api/me` endpoint checks the bearer token with the issuer on each call.
5. In Customers, invite an inbox you control. Open the installed example, choose **Sign in**, receive the code, and return to the app. **Call the protected API** shows the subject returned by your own service. **Refresh session** renews access. **Sign out** revokes the grant and opens hosted sign-out. After a suspension the next protected API call is refused.

## Build or add to an existing project

Open `CustomerLogin.xcodeproj` in Xcode 16 or later. Set the application target’s `AUTH_HOST`, `AUTH_CLIENT`, `AUTH_RESOURCE_HOST` and `AUTH_RESOURCE_PATH` build settings. Set your team and bundle identifier on that target. Run it on iOS 17.4 or later. The Keychain entry is bound to the issuer, client and API. The included Xcode project pins AppAuth. To regenerate it after editing `project.yml`, run `xcodegen generate`. In an existing Swift app, add the same AppAuthCore package dependency, the associated domains and the configuration keys from Info.plist, and use the account and Keychain code in Sources.

Production has its own client, resource credential, permanent account hostname and verified sender. Build the production app with the production hostname and public client ID. Physical iOS builds need a provisioning profile with associated domains. Keep production signing material, the API credential, tokens and authentication logs out of the repository.
