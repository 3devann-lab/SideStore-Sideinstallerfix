//
//  TabBarController.swift
//  AltStore
//
//  Created by Riley Testut on 9/19/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit
#if os(iOS)
import SwiftUI
#endif

extension TabBarController
{
    private enum Tab: Int, CaseIterable
    {
        case news
        case sources
        case browse
        case myApps
        case settings
    }
}

final class TabBarController: UITabBarController
{
    private var initialSegue: (identifier: String, sender: Any?)?
    
    private var _viewDidAppear = false
    
    private var sourcesViewController: SourcesViewController!
    private var newsViewController: UIViewController?
    private weak var homeNavigationController: UINavigationController?
    private weak var myAppsNavigationController: UIViewController?
    private weak var settingsNavigationController: UIViewController?
    
    required init?(coder aDecoder: NSCoder)
    {
        super.init(coder: aDecoder)
        
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.importApp(_:)), name: AppDelegate.importAppDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.presentSources(_:)), name: AppDelegate.addSourceDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.openErrorLog(_:)), name: ToastView.openErrorLogNotification, object: nil)
    }
    
    override func viewDidLoad() 
    {
        super.viewDidLoad()
        debugLog("[TabBarController] viewDidLoad()")
        
        let browseNavigationController = self.viewControllers![Tab.browse.rawValue] as! UINavigationController
        browseNavigationController.tabBarItem.image = UIImage(systemName: "bag")
        
        let sourcesNavigationController = self.viewControllers![Tab.sources.rawValue] as! UINavigationController
        self.sourcesViewController = sourcesNavigationController.viewControllers.first as? SourcesViewController

        self.myAppsNavigationController = self.viewControllers?[Tab.myApps.rawValue]
        self.settingsNavigationController = self.viewControllers?[Tab.settings.rawValue]

        #if os(iOS)
        self.installHomeAndFilesTabs()
        #endif
    }

    #if os(iOS)
    private func installHomeAndFilesTabs()
    {
        guard let controllers = self.viewControllers, controllers.count == Tab.allCases.count,
              let newsNavigationController = controllers[Tab.news.rawValue] as? UINavigationController,
              let sourcesNavigationController = controllers[Tab.sources.rawValue] as? UINavigationController
        else { return }

        self.newsViewController = newsNavigationController.viewControllers.first
        sourcesNavigationController.setViewControllers([], animated: false)

        let homeView = HomeView(
            onOpenSources: { [weak self] in self?.showOnHome(self?.sourcesViewController) },
            onOpenNews: { [weak self] in self?.showOnHome(self?.newsViewController) },
            onOpenHealthCheck: { [weak self] in
                let controller = UIHostingController(rootView: HealthCheckView())
                controller.title = NSLocalizedString("Health Check", comment: "")
                self?.showOnHome(controller)
            },
            onOpenSettings: { [weak self] in self?.switchTo(self?.settingsNavigationController) },
            onOpenMyApps: { [weak self] in self?.switchTo(self?.myAppsNavigationController) },
            onOpenAppIDs: { [weak self] in ToolsPresenter.present(AppIDManagerView(), from: self) },
            onOpenTools: { [weak self] in ToolsPresenter.present(ToolsView(), from: self) },
            onOpenTroubleshooter: { [weak self] in ToolsPresenter.present(TroubleshooterView(), from: self) }
        )
        let homeController = UIHostingController(rootView: homeView)
        homeController.title = NSLocalizedString("Home", comment: "")
        homeController.navigationItem.largeTitleDisplayMode = .always
        homeController.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "wrench.and.screwdriver.fill"),
            primaryAction: UIAction { [weak self] _ in ToolsPresenter.present(ToolsView(), from: self) })
        homeController.view.backgroundColor = .systemBackground
        newsNavigationController.setViewControllers([homeController], animated: false)
        newsNavigationController.tabBarItem = UITabBarItem(title: NSLocalizedString("Home", comment: ""),
                                                           image: UIImage(systemName: "house"),
                                                           selectedImage: UIImage(systemName: "house.fill"))
        self.homeNavigationController = newsNavigationController

        let filesController = UIHostingController(rootView: FilesRootView())
        filesController.view.backgroundColor = .systemBackground
        filesController.tabBarItem = UITabBarItem(title: NSLocalizedString("Files", comment: ""),
                                                  image: UIImage(systemName: "folder"),
                                                  selectedImage: UIImage(systemName: "folder.fill"))

        self.viewControllers = [
            newsNavigationController,
            controllers[Tab.browse.rawValue],
            controllers[Tab.myApps.rawValue],
            filesController,
            controllers[Tab.settings.rawValue]
        ]

        if #available(iOS 26.0, *)
        {
            self.tabBarMinimizeBehavior = .onScrollDown
        }
    }

    private func showOnHome(_ viewController: UIViewController?)
    {
        guard let viewController, let navigationController = self.homeNavigationController else { return }
        self.selectedViewController = navigationController

        if navigationController.viewControllers.contains(viewController)
        {
            navigationController.popToViewController(viewController, animated: true)
        }
        else
        {
            navigationController.popToRootViewController(animated: false)
            navigationController.pushViewController(viewController, animated: true)
        }
    }
    #endif

    private func switchTo(_ viewController: UIViewController?)
    {
        guard let viewController else { return }
        self.selectedViewController = viewController
    }
    
    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)
        debugLog("[TabBarController] viewDidAppear() — TabBarController is now visible")
        
        _viewDidAppear = true
        
        if let (identifier, sender) = self.initialSegue
        {
            self.initialSegue = nil
            self.performSegue(withIdentifier: identifier, sender: sender)
        }
    }
    
    override func performSegue(withIdentifier identifier: String, sender: Any?)
    {
        guard _viewDidAppear else {
            self.initialSegue = (identifier, sender)
            return
        }
        
        super.performSegue(withIdentifier: identifier, sender: sender)
    }
}

extension TabBarController
{
    @objc func presentSources(_ sender: Any)
    {
        if let presentedViewController = self.presentedViewController
        {
            presentedViewController.dismiss(animated: true) {
                self.presentSources(sender)
            }
            
            return
        }
                
        #if os(iOS)
        if self.homeNavigationController != nil
        {
            self.showOnHome(self.sourcesViewController)
        }
        else
        {
            self.selectedIndex = Tab.sources.rawValue
        }
        #else
        self.selectedIndex = Tab.sources.rawValue
        #endif

        if let notification = (sender as? Notification), let sourceURL = notification.userInfo?[AppDelegate.addSourceDeepLinkURLKey] as? URL
        {
            self.sourcesViewController?.deepLinkSourceURL = sourceURL
        }
    }
}

private extension TabBarController
{
    @objc func importApp(_ notification: Notification)
    {
        self.switchTo(self.myAppsNavigationController ?? self.viewControllers?[Tab.myApps.rawValue])
    }

    @objc func openErrorLog(_ notification: Notification)
    {
        self.switchTo(self.settingsNavigationController ?? self.viewControllers?[Tab.settings.rawValue])
    }
}
