import AppKit
import SwiftUI
@main struct Check {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.prohibited)
  let settings=AppSettings();let scheduler=RefreshScheduler(settings:settings,adapters:[])
  let old=settings.keepFloating;defer {settings.keepFloating=old}
  let floating=FloatingPanelController.shared
  func window(_ title:String)->NSWindow { NSApp.windows.first(where:{$0.title==title})! }
  settings.keepFloating=true;floating.setVisible(true,scheduler:scheduler,settings:settings)
  let monitor=window("额度监控");assert(monitor.isVisible)
  SettingsPanelController.shared.show(scheduler:scheduler,settings:settings,sourceWindow:monitor)
  assert(!monitor.isVisible,"Settings must hide floating monitor")
  assert(window("设置").isVisible)
  window("设置").close();assert(monitor.isVisible,"Closing settings restores an explicitly open monitor")
  monitor.close();assert(!settings.keepFloating,"Closing monitor must clear the pinned setting")
  SettingsPanelController.shared.show(scheduler:scheduler,settings:settings)
  assert(!monitor.isVisible,"App activation must not resurrect a closed monitor")
  window("设置").close();assert(!monitor.isVisible)
  SettingsPanelController.shared.show(scheduler:scheduler,settings:settings)
  settings.keepFloating=true;floating.setVisible(true,scheduler:scheduler,settings:settings)
  assert(!monitor.isVisible,"Enabling pinned mode inside settings waits for settings close")
  window("设置").close();assert(monitor.isVisible)
  monitor.close()
  let popup=NSPanel(contentRect:NSRect(x:0,y:0,width:100,height:100),styleMask:[.borderless],backing:.buffered,defer:false)
  popup.orderFront(nil)
  SettingsPanelController.shared.show(scheduler:scheduler,settings:settings,sourceWindow:popup)
  assert(!popup.isVisible,"Settings must dismiss its source popup")
  assert(!monitor.isVisible)
  window("设置").close()
  print("PASS: settings isolation, pin close, app activation, restore, settings toggle")
 }
}
