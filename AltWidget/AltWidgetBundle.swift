//
//  AltWidgetBundle.swift
//  AltWidgetExtension
//
//  Created by Riley Testut on 8/22/23.
//  Copyright © 2023 Riley Testut. All rights reserved.
//

import SwiftUI
import WidgetKit

@main
struct AltWidgetBundle: WidgetBundle
{
    var body: some Widget {
        AppDetailWidget()
        
        IconLockScreenWidget()
        TextLockScreenWidget()
        
        ActiveAppsWidget()

        NextExpiryWidget()

        if #available(iOSApplicationExtension 16.1, *) {
            SideStoreLiveActivity()
        }

        if #available(iOSApplicationExtension 18.0, *) {
            RefreshAppsControl()
            LaunchJITControl()
            StopLocationControl()
            ScriptsControl()
        }
    }
}
