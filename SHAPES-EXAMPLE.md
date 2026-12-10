# Shapes Example

This quickstart is written specifically for native iOS apps that are written in Swift and using Moya for making the API calls that you wish to protect with Approov. This quickstart provides a step-by-step example of integrating Approov into an app using a simple `Shapes` example that shows a geometric shape based on a request to an API backend that can be protected with Approov.

## WHAT YOU WILL NEED
* Access to a trial or paid Approov account
* The `approov` command line tool [installed](https://approov.io/docs/latest/approov-installation/) with access to your account
* [Xcode](https://developer.apple.com/xcode/) installed (version 27.2 is used in this guide; CI builds with 26.4)
* An Apple mobile device or simulator with iOS 15 or higher
* The contents of this repo

## MOYA FRAMEWORK
 
We include [Moya](https://github.com/Moya/Moya) as a `swift package manager` dependency in our project.
 
## RUN THE SHAPES APP WITHOUT APPROOV

Open the `ApproovShapes.xcodeproj` project in the `shapes-app` folder using `File->Open` in Xcode. Ensure the `ApproovShapes` project is selected at the top of Xcode's project explorer panel.

Select your code signing certificate in the `Signing & Capabilities` tab and run the application on your preferred device.

![Codesign App](readme-images/codesign-app.png)

Once the application is running you will see the Shapes screen:

<p>
   <img src="readme-images/app-startup.png" width="256" title="Shapes App Startup">
</p>

The protection meter at the top shows which checks the shapes endpoint makes. It reads the path of the shapes endpoint, so it changes as you follow this guide. The two buttons at the bottom are `Say hello` and `Get shape`.

Tap `Say hello` and you should see this:

<p>
   <img src="readme-images/hello-okay.png" width="256" title="Hello Okay">
</p>

This checks the connectivity by connecting to the endpoint `https://shapes.approov.io/hello`. Now tap `Get shape` and you will see this (or another shape):

<p>
   <img src="readme-images/shape.png" width="256" title="Shape">
</p>

This contacts `https://shapes.approov.io/v1/shapes` to get the name of a random shape. This endpoint is protected with an API key that is built into the code, and therefore can be easily extracted from the app. The meter shows API key only.

When a request fails, the card shows the API's reason, a "What to check" hint and, if the API sends one, the request ID. The app also logs one line for each result, for example `Shapes GET /v3/shapes 400 token_missing 6e91b433-a320-444d-99fb-31a61410ed39`. Include this line if you contact Approov support.

Every request also sends the `X-Approov-Quickstart` header, which tells the Shapes API which quickstart made it. It is set in `MyService.swift`, next to the API key. You do not need to change it.

The subsequent steps of this guide show you how to provide better protection, either using an Approov token or by migrating the API key to become an Approov managed secret.

## ADD THE APPROOV SERVICE ALAMOFIRE

The sample project already includes the `approov-service-alamofire` **3.7.0** package, with the Approov SDK 3.7.0, so you do not need to add it here. In your own app, add it as described in [adding the dependency](README.md#adding-approov-service-dependency). The package provides the `ApproovAFSession` module, which includes the `ApproovSession` networking class.

## ENSURE THE SHAPES API IS ADDED

In order for Approov tokens to be generated for the shapes endpoint `https://shapes.approov.io/v3/shapes` it is necessary to inform Approov about it:

```
approov api -add shapes.approov.io
```

Tokens for this domain will be automatically signed with the specific secret for this domain, rather than the normal one for your account.

## MODIFY THE APP TO USE APPROOV

The Approov integration for the app is in `ShapesNetworking.swift`, with each part explained by an `APPROOV STEP` comment. Three changes switch the app over to it.

First, set `ApproovConfig` in `shapes-app/ApproovShapes/Info.plist` to your account's configuration string. It is in your onboarding email, or you can get it with:

```
approov sdk -getConfigString
```

Do not commit the configured file.

Next, initialize Approov at launch. In `AppDelegate.swift`, uncomment the three lines below the marker:

```swift
// *** UNCOMMENT THE 3 LINES BELOW TO USE APPROOV
let config = Bundle.main.object(forInfoDictionaryKey: "ApproovConfig") as? String ?? ""
let signing = Bundle.main.object(forInfoDictionaryKey: "ApproovMessageSigning") as? Bool ?? false
ShapesNetworking.initialize(config: config, messageSigning: signing)
```

Finally, make the Moya provider use Approov. In `ViewController.swift`, comment out the plain provider and uncomment the Approov one:

```swift
// *** COMMENT OUT IF USING APPROOV
// provider = MoyaProvider<MyService>()
// *** UNCOMMENT TO USE APPROOV: an Approov-backed provider for every protected request
provider = try? ShapesNetworking.makeProvider()
```

The provider is now backed by an `ApproovSession`, which adds the `Approov-Token` header and pins the connection so that no man-in-the-middle can eavesdrop on it. With a configuration set, `Get shape` now uses the protected endpoint `https://shapes.approov.io/v3/shapes`, which requires a valid Approov token, and the protection meter shows API key and Approov. If initialization fails, the app keeps working, but the request is sent without a token and the backend rejects it (see [failure handling](README.md#failure-handling)). The embedded API key belongs to the public Shapes demonstration; never embed your production API credentials this way.

The rest of the app is in `ShapesClient.swift`, which makes the requests through the Moya provider and explains each result, including Approov errors such as a rejected device or a failed pinning check, and the screen files (`ShapesView.swift` and the files it uses). You do not need to change them.

## ADD YOUR SIGNING CERTIFICATE TO APPROOV

You should add the signing certificate used to sign apps. These are available in your Apple development account portal. Go to the initial screen showing program resources:

![Apple Program Resources](readme-images/program-resources.png)

Click on `Certificates` and you will be presented with the full list of development and distribution certificates for the account. Click on the certificate being used to sign applications from your particular Xcode installation and you will be presented with the following dialog:

![Download Certificate](readme-images/download-cert.png)

Now click on the `Download` button and a file with a `.cer` extension is downloaded, e.g. `development.cer`. Add it to Approov with:

```
approov appsigncert -add development.cer -autoReg
```

This ensures that any app signed with the certificate will be recognized by Approov.

If it is not possible to download the correct certificate from the portal then it is also possible to [add app signing certificates from the app](https://approov.io/docs/latest/approov-usage-documentation/#adding-apple-app-signing-certificates-from-app).

> **IMPORTANT:** Apps built to run on the iOS simulator are not code signed and thus auto-registration does not work for them. In this case you can consider [forcing a device ID to pass](https://approov.io/docs/latest/approov-usage-documentation/#forcing-a-device-id-to-pass) to get a valid attestation.

## RUNNING THE SHAPES APP WITH APPROOV

Run the app (without any debugger attached) and tap `Get shape`. You should now see this (or another shape):

<p>
   <img src="readme-images/shape-approoved.png" width="256" title="Shape Approoved">
</p>

This means that the app is getting a validly signed Approov token to present to the shapes endpoint.

## WHAT IF I DON'T GET SHAPES

If you still don't get a valid shape then there are some things you can try. Remember this may be because the device you are using has some characteristics that cause rejection for the currently set [Security Policy](https://approov.io/docs/latest/approov-usage-documentation/#security-policies) on your account:

* Ensure that the version of the app you are running is signed with the correct certificate.
* Read the card: it shows the API's reason, for example "The request has no Approov-Token header", and a hint on what to check.
* Look at the console output from the device using the [Console](https://support.apple.com/en-gb/guide/console/welcome/mac) app from MacOS. This provides console output for a connected simulator or physical device. Select the device and search for `Shapes GET` to see the result of each request, or for `ApproovService` to obtain specific logging related to Approov. This will show lines including the loggable form of any tokens obtained by the app. You can easily [check](https://approov.io/docs/latest/approov-usage-documentation/#loggable-tokens) the validity and find out any reason for a failure.
* Use `approov metrics` to see [Live Metrics](https://approov.io/docs/latest/approov-usage-documentation/#metrics-graphs) of the cause of failure.
* You can use a debugger or simulator and get valid Approov tokens on a specific device by ensuring you are [forcing a device ID to pass](https://approov.io/docs/latest/approov-usage-documentation/#forcing-a-device-id-to-pass). As a shortcut, you can use the `latest` as discussed so that the `device ID` doesn't need to be extracted from the logs or an Approov token.
* Also, you can use a debugger and get valid Approov tokens on any device if you [mark the signing certificate as being for development](https://approov.io/docs/latest/approov-usage-documentation/#development-app-signing-certificates).
* Inspect any exceptions for additional information.

## SHAPES APP WITH INSTALLATION MESSAGE SIGNING

This section shows how to add message signing as an additional layer of protection in addition to an Approov token.

The v5 endpoint checks the installation message signature only. If your app also sends an account message signature, the endpoint accepts it but does not check it. Account signatures use a secret that is private to your Approov account, and the Shapes server is shared by every account. A request that carries only an account signature is rejected.

1. Set `ApproovConfig` to the account SDK configuration and set the Boolean `ApproovMessageSigning` to `YES` in `Info.plist`.

2. The app enables the signing mutator after successful initialization and automatically selects `https://shapes.approov.io/v5/shapes`. Without an account configuration, signing stays off.

3. Configure Approov to add the public message signing key to the Approov token. This key is used by the v5 endpoint to perform its message signature check.

```shell
approov policy -setInstallPubKey on
```

4. Build and run the app again and tap `Get shape`. You should see this (or another shape):

<p>
   <img src="readme-images/shape-signed.png" width="256" title="Shape Signed">
</p>

This indicates that in addition to the app obtaining a validly signed Approov token, the message also has a valid signature. The meter fills Signature only when the response says the install signature was valid. If message signing is off for your account, the API still returns a shape, and the meter says that the requests are not signed. In the screenshot above the API confirmed the signature, so all three segments are filled and the meter says "Each request is also signed by this app install." The card also shows the request ID the API sent.

## SHAPES APP WITH SECRETS PROTECTION

This section provides an illustration of an alternative option for Approov protection if you are not able to modify the backend to add an Approov Token check. We are going to be using `https://shapes.approov.io/v1/shapes` that simply checks for an API key. Keep `ApproovConfig` set and set `ApproovMessageSigning` to `NO`.

The `Api-Key` header in `MyService.swift` also needs to be changed as follows, removing the actual API key out of the code. Uncomment the line containing `"shapes_api_key_placeholder"` (commenting the previous definition):

```swift
// *** COMMENT IF USING APPROOV SECRETS PROTECTION
                ,"Api-Key" : "yXClypapWNHIifHUWmBIyPFAm"
                // *** UNCOMMENT IF USING APPROOV SECRETS PROTECTION
//                ,"Api-Key" : "shapes_api_key_placeholder"
```

You must inform Approov that it should map `shapes_api_key_placeholder` to `yXClypapWNHIifHUWmBIyPFAm` (the actual API key) in requests as follows:

```
approov secstrings -addKey shapes_api_key_placeholder -predefinedValue yXClypapWNHIifHUWmBIyPFAm
```

> Note that this command requires an [admin role](https://approov.io/docs/latest/approov-usage-documentation/#account-access-roles).

Next we need to inform Approov that it needs to substitute the placeholder value for the real API key on the `Api-Key` header, and point `Get shape` back at the v1 endpoint. In `ShapesNetworking.swift`, uncomment the two lines below the marker. They run only after successful protected initialization:

```swift
// *** UNCOMMENT IF USING APPROOV SECRETS PROTECTION
ApproovService.addSubstitutionHeader(header: "Api-Key", prefix: nil)
shapeTarget = .Shape
```

This processes the headers and replaces in the actual API key as required. Substitution applies to headers declared in `MyService.headers`. It does not apply to headers added by a Moya plugin; see [Moya options](MOYA-OPTIONS.md#moya-plugins-and-approov).

Build and run the app and tap `Get shape`. You should now see this (or another shape):

<p>
   <img src="readme-images/shape.png" width="256" title="Shape">
</p>

This means that the app is able to access the API key, even though it is no longer embedded in the app code, and provide it to the shapes request.

## RELEASE VALIDATION

Before releasing your own app, complete the [pre-release checks](TESTING.md#before-you-release), including removing force-pass entries and development keys from your account.
