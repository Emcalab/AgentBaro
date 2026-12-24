import Foundation

public enum AppMetadata {
    public static let appName = "AgentBaro"
    public static let version = "1.0.2"
    public static let build = "3"
    public static let author = "Emcalab"
    public static let copyright = "Copyright © 2026 Emcalab"
    public static let licenseName = "MIT License"
    public static let repositoryURL = URL(string: "https://github.com/Emcalab/AgentBaro")!

    public static var bundleVersionDisplay: String {
        if let infoVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           !infoVersion.isEmpty {
            return infoVersion
        }
        return version
    }

    public static var bundleBuildDisplay: String {
        if let infoBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           !infoBuild.isEmpty {
            return infoBuild
        }
        return build
    }

    public static let mitLicenseText = """
    MIT License

    Copyright (c) 2026 Emcalab

    Permission is hereby granted, free of charge, to any person obtaining a copy \
    of this software and associated documentation files (the "Software"), to deal \
    in the Software without restriction, including without limitation the rights \
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
    copies of the Software, and to permit persons to whom the Software is \
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all \
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
    SOFTWARE.
    """
}
