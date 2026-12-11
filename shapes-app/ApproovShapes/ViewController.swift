// MIT License
//
// Copyright (c) 2016-present, Approov Ltd.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files
// (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge,
// publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so,
// subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
// MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR
// ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH
// THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

import UIKit
import Moya

class ViewController: UIViewController {
    // Retained for the view's lifetime: requests are cancelled if their provider is released.
    var provider: MoyaProvider<MyService>?

    // Makes the requests and reads the results (see ShapesClient.swift). It is created on first use, after
    // viewDidLoad has set up the provider. AppDelegate.swift has already chosen the shapes endpoint.
    lazy var shapesClient = ShapesClient(provider: provider, shapeTarget: ShapesNetworking.shapeTarget)

    override func viewDidLoad() {
        super.viewDidLoad()
        // *** COMMENT OUT IF USING APPROOV
        provider = MoyaProvider<MyService>()
        // *** UNCOMMENT TO USE APPROOV: an Approov-backed provider for every protected request
        // provider = try? ShapesNetworking.makeProvider()

        // Set up the screen
        shapesView.configure(subtitle: "Swift · Moya", shapesPath: shapesClient.shapesPath)
        shapesView.helloButton.addTarget(self, action: #selector(checkHello), for: .touchUpInside)
        shapesView.shapeButton.addTarget(self, action: #selector(checkShape), for: .touchUpInside)
    }

    // The screen, from Main.storyboard (see ShapesView.swift)
    var shapesView: ShapesView { return view as! ShapesView }

    // Check hello endpoint
    @objc func checkHello() {
        let started = shapesClient.sayHello { result in
            self.shapesView.show(result)
        }
        if started {
            shapesView.showLoading(path: ShapesClient.path(of: .Hello), from: shapesView.helloButton)
        }
    }

    // Check shapes endpoint
    @objc func checkShape() {
        let started = shapesClient.getShape { result in
            self.shapesView.show(result)
        }
        if started {
            shapesView.showLoading(path: shapesClient.shapesPath, from: shapesView.shapeButton)
        }
    }
}
