//
//  SideStoreControls.swift
//  AltWidgetExtension
//

import SwiftUI
import WidgetKit
import AppIntents

@available(iOSApplicationExtension 18.0, *)
struct RefreshAppsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "SideStoreRefreshControl") {
            ControlWidgetButton(action: OpenURLIntent(SideStoreControlLinks.refresh)) {
                Label("Refresh Apps", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Refresh Apps")
        .description("Open SideStore and refresh your apps.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct LaunchJITControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "SideStoreJITControl") {
            ControlWidgetButton(action: OpenURLIntent(SideStoreControlLinks.jit)) {
                Label("Launch with JIT", systemImage: "bolt.fill")
            }
        }
        .displayName("Launch with JIT")
        .description("Pick an app to launch with JIT.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct StopLocationControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "SideStoreLocationControl") {
            ControlWidgetButton(action: OpenURLIntent(SideStoreControlLinks.stopLocation)) {
                Label("Real Location", systemImage: "location.slash.fill")
            }
        }
        .displayName("Stop Fake Location")
        .description("Go back to your real GPS location.")
    }
}

@available(iOSApplicationExtension 18.0, *)
struct ScriptsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "SideStoreScriptsControl") {
            ControlWidgetButton(action: OpenURLIntent(SideStoreControlLinks.scripts)) {
                Label("Scripts", systemImage: "curlybraces")
            }
        }
        .displayName("SideStore Scripts")
        .description("Open your scripts.")
    }
}
