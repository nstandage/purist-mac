import PuristCore
import UIKit

/// UIKit: a message can come while any sheet is open, from something started earlier. SwiftUI only shows an alert from
/// the screen that owns it, and not over a sheet on top of that.
@MainActor
enum Alerts {
	static func show(_ title: String, _ text: String) {
		let a = UIAlertController(title: title, message: text, preferredStyle: .alert)
		a.addAction(UIAlertAction(title: "OK", style: .default))
		present(a)
	}
	static func ask(_ q: Question?, cancelled: @escaping () -> Void = {}, then: @escaping () -> Void) {
		guard let q else { return then() }
		let a = UIAlertController(title: q.title, message: q.text, preferredStyle: .alert)
		a.addAction(UIAlertAction(title: q.button == "Cancel" ? "Cancel Task" : q.button, style: q.destructive ? .destructive : .default) { _ in then() })
		a.addAction(UIAlertAction(title: q.button == "Cancel" ? "Don’t Cancel" : "Cancel", style: .cancel) { _ in cancelled() })
		present(a)
	}

	private static var queue: [UIAlertController] = []
	private static func present(_ a: UIAlertController) {
		queue.append(a)
		if queue.count == 1 { next(tries: 0) }
	}
	private static func next(tries: Int) {
		guard let a = queue.first else { return }
		func again() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { next(tries: tries + 1) } }
		let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
		guard var top = scene?.keyWindow?.rootViewController else { return again() }
		while let p = top.presentedViewController { top = p }
		// One at a time, and not while a sheet is on its way in or out.
		guard !(top is UIAlertController), !top.isBeingDismissed, !top.isBeingPresented, top.viewIfLoaded?.window != nil else { return again() }
		top.present(a, animated: true) { queue.removeFirst(); next(tries: 0) }
	}
}

/// UIKit: SwiftUI has no way to hear a shake.
extension UIWindow {
	open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
		super.motionEnded(motion, with: event)
		guard motion == .motionShake else { return }
		let model = AppModel.shared
		guard let step = model.actions.undoSteps.last else { return model.undo() }
		Alerts.ask(Question(title: "Undo “\(step.label)”?", text: "", button: "Undo")) { model.undo() }
	}
}
