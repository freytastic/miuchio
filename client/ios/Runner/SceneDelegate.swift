import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var cover: UIVisualEffectView?
  private var observers: [NSObjectProtocol] = []

  // The app switcher snapshot is taken before Flutter can draw its own
  // cover, so a native blur goes over the window as the scene resigns
  override init() {
    super.init()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UIScene.willDeactivateNotification, object: nil, queue: .main
      ) { [weak self] note in
        self?.shield(note.object as? UIWindowScene)
      },
      center.addObserver(
        forName: UIScene.didActivateNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.unshield()
      },
    ]
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  private func shield(_ scene: UIWindowScene?) {
    guard cover == nil,
      let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
    else { return }
    let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterialDark))
    view.frame = window.bounds
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(view)
    cover = view
  }

  private func unshield() {
    cover?.removeFromSuperview()
    cover = nil
  }
}
