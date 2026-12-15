// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// What Marionette Keys asks of its privileged helper. Built into both the app and the helper.
@objc protocol PowerHelperProtocol {
    /// Turns system sleep off or back on, lid closing included; replies whether it took effect.
    func setSleepDisabled(_ disabled: Bool, reply: @escaping @Sendable (Bool) -> Void)
}

enum PowerHelper {
    /// The helper's launchd label and Mach service name.
    static let machServiceName = "com.jazminli.MarionetteKeys.PowerHelper"
    /// The launchd property list inside the app's Contents/Library/LaunchDaemons.
    static let plistName = "com.jazminli.MarionetteKeys.PowerHelper.plist"
    /// Signed by this team, with this identifier: who may talk to whom.
    static let teamID = "GZQ8FJW98B"
    static let appRequirement =
        "identifier \"com.jazminli.MarionetteKeys\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    static let helperRequirement =
        "identifier \"\(machServiceName)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
}
