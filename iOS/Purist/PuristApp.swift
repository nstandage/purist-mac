import PuristCore
import SwiftUI

@main
struct PuristApp: App {
	private let model: AppModel
	@Environment(\.scenePhase) private var phase
	init() {
		#if DEV
		DevSetup.run()
		#endif
		// After the line above, which decides what it starts with.
		model = .shared
		#if DEV
		DumpMode.runIfAsked()
		#endif
	}
	var body: some Scene {
		WindowGroup {
			RootView()
				.environment(model).environment(model.preferences).environment(model.navigator)
				.onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in model.refreshSoon() }
		}
		.onChange(of: phase, initial: true) { _, now in
			switch now {
			case .active: model.wake()
			case .background: model.sleep()
			default: break
			}
		}
	}
}

struct RootView: View {
	@Environment(AppModel.self) private var model
	@Environment(Navigator.self) private var navigator
	@Environment(\.horizontalSizeClass) private var width
	/// Follows the width a moment later. Changing the whole layout while the window is still being resized can stop
	/// the app inside SwiftUI when VoiceOver or a UI test is running (iOS 18.5).
	@State private var wide: Bool?
	var body: some View {
		let now = width == .regular
		Group { if wide ?? now { WideView() } else { TabsView() } }
			.modifier(SheetHost())
			.onAppear { if wide == nil { widthChanged(now); wide = now } }
			.task(id: now) {
				guard wide != nil, wide != now else { return }
				try? await Task.sleep(for: .milliseconds(350))
				guard !Task.isCancelled else { return }
				widthChanged(now)
				wide = now
			}
	}
	/// Keeps the same place when an iPad's window goes from wide to narrow or back.
	private func widthChanged(_ wide: Bool) {
		guard navigator.isWide != wide else { return }
		navigator.isWide = wide
		if wide {
			let tabRoute: Route? = if case .slot(let r) = navigator.tab { r } else { nil }
			navigator.route = navigator.paths[navigator.tab]?.last ?? tabRoute ?? .inbox
		} else if let route = navigator.route {
			if model.preferences.slots.contains(where: { $0.route == route }) { navigator.tab = .slot(route); navigator.paths[navigator.tab] = [] } else { navigator.tab = .home; navigator.paths[.home] = [route] }
		}
	}
}

/// iPhone, and a narrow iPad window.
struct TabsView: View {
	@Environment(AppModel.self) private var model
	@Environment(Preferences.self) private var preferences
	@Environment(Navigator.self) private var navigator
	var body: some View {
		@Bindable var navigator = navigator
		TabView(selection: $navigator.tab) {
			Tab("Home", systemImage: "house", value: Navigator.Tab.home) {
				stack(.home) { HomeView() }
			}.badge(model.attention.count)
			ForEach(shown) { slot in
				let place = model.snapshot?.place(slot.route)
				Tab(place?.name ?? slot.name, systemImage: place?.symbol ?? slot.symbol, value: Navigator.Tab.slot(slot.route)) {
					stack(.slot(slot.route)) { TaskListView(route: slot.route) }
				}
			}
		}
		.onChange(of: shown) { _, now in if case .slot(let r) = navigator.tab, !now.contains(where: { $0.route == r }) { navigator.tab = .home } }
	}
	/// Without what is gone. Settings says which those are.
	private var shown: [Slot] { preferences.slots.filter { model.snapshot == nil || model.snapshot?.place($0.route) != nil } }
	private func stack<V: View>(_ tab: Navigator.Tab, @ViewBuilder _ root: () -> V) -> some View {
		NavigationStack(path: navigator.path(tab)) { root().navigationDestination(for: Route.self) { TaskListView(route: $0) } }
	}
}

/// iPad: sidebar, list and details.
struct WideView: View {
	@Environment(AppModel.self) private var model
	@Environment(Navigator.self) private var navigator
	/// A guess by the screen, so the sidebar doesn't come and go at the start. The window's own width decides.
	@State private var columns: NavigationSplitViewVisibility = UIScreen.main.bounds.width >= 1000 ? .all : .doubleColumn
	/// Upright, there is room for two columns. The sidebar comes and goes.
	@State private var isNarrow = false
	var body: some View {
		NavigationSplitView(columnVisibility: $columns) {
			HomeView().navigationSplitViewColumnWidth(min: 285, ideal: 290, max: 380)
		} content: {
			NavigationStack { TaskListView(route: navigator.route ?? .inbox) }.navigationSplitViewColumnWidth(min: 260, ideal: isNarrow ? (columns == .all ? 270 : 380) : 400, max: 560)
		} detail: {
			NavigationStack {
				if let id = navigator.task, model.actions.task(id) != nil { TaskDetails(ids: [id], isSheet: false).id(id) }
				else if case .project(let path)? = navigator.route, model.snapshot?.project(path) != nil { ProjectDetails(path: path, isSheet: false).id(path) }
				else { ContentUnavailableView("Nothing selected", systemImage: "checkmark.circle") }
			}.navigationSplitViewColumnWidth(min: 340, ideal: 460)
		}
		.navigationSplitViewStyle(.balanced)
		.onGeometryChange(for: Bool.self) { $0.size.width >= 1000 } action: { isNarrow = !$0; columns = $0 ? .all : .doubleColumn }
		.onChange(of: navigator.route) {
			navigator.task = nil
			if isNarrow { withAnimation { columns = .doubleColumn } }
		}
	}
}

#if DEV
/// Lets tests start the development app with a server and clean settings.
@MainActor
enum DevSetup {
	static func run() {
		let env = ProcessInfo.processInfo.environment
		if env["PURIST_RESET"] != nil {
			UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
			if Shared.folder != nil { Shared.defaults.removeObject(forKey: "server") }
			try? FileManager.default.removeItem(at: URL.applicationSupportDirectory.appendingPathComponent("Purist"))
			if let f = Shared.box?.folder { try? FileManager.default.removeItem(at: f) }
		}
		if env["PURIST_STILL"] != nil { UIView.setAnimationsEnabled(false) }
		if let server = env["PURIST_SERVER"], let token = env["PURIST_TOKEN"], case .success(let url) = ServerAccess.address(server, insecure: true) { try? Shared.save(ServerAccess(address: url, token: token)) }
	}
}

/// Writes down what every list's rows say, as the Mac app's `--dump` does, for scripts/compare-views.mjs --ios.
@MainActor
enum DumpMode {
	static func runIfAsked() {
		guard let file = ProcessInfo.processInfo.environment["PURIST_DUMP"] else { return }
		Task {
			let model = AppModel.shared
			await model.refresh()
			guard model.store.reach == .ok, let s = model.snapshot else { fatalError("\(model.store.reach)") }
			var routes: [(String, Route)] = [("inbox", .inbox), ("upcoming", .upcoming)]
			routes += s.perspectives.map { ("perspective:\($0.id)", .perspective($0.id)) }
			routes += s.projects.map { ("project:\($0.path)", .project($0.path)) }
			routes += s.tags.map { ("tag:\($0.tag)", .tag($0.tag)) }
			var views: [String: Any] = [:]
			for open in [false, true] {
				for (name, route) in routes {
					let list = ListModel(route: route)
					list.refresh()
					if open { list.openEverything() }
					views["\(open ? "open" : "closed")|\(name)"] = ["title": s.place(route)?.name ?? list.content.title, "error": s.view(route)?.error ?? "", "rows": list.content.items.map { describe($0, list.today) }] as [String: Any]
				}
			}
			let sidebar = s.sidebar.flattened.map { i -> [String: Any] in
				["title": i.title, "count": i.count, "overdue": i.overdue, "today": i.dueToday, "depth": i.project?.depth ?? 0, "onHold": i.project?.onHold ?? false,
				 "stalled": i.project?.stalled ?? false, "urgency": i.project?.urgency?.rawValue ?? "", "notStarted": i.project?.notStarted ?? false]
			}
			try! JSONSerialization.data(withJSONObject: ["views": views, "sidebar": sidebar], options: [.sortedKeys, .prettyPrinted]).write(to: URL(fileURLWithPath: file), options: .atomic)
		}
	}
	private static func describe(_ item: ListItem, _ today: String) -> [String: Any] {
		switch item {
		case .header(_, let title): return ["kind": "header", "title": title]
		case .nothing, .draft: return ["kind": "nothing"]
		case .dueProject(let d): return ["kind": "project", "path": d.project.path, "count": d.project.openTasks ?? 0, "late": d.late]
		case .row(let r):
			let section = r.id.section
			return ["kind": "task", "key": r.task.key, "under": section.contains("|") ? String(section.split(separator: "|", maxSplits: 1)[1]) : "", "depth": r.depth, "dimmed": r.dimmed,
			        "title": String(RowText.parts(r.task.text, r.task.parts).characters), "details": r.details(today: today, locale: Locale(identifier: "en_US")).map(\.text), "notes": r.open ? r.task.notes.map(\.text) : []]
		}
	}
}
#endif
