import PuristCore
import SwiftUI

enum Sheet: Hashable, Identifiable {
	case quickAdd
	/// Starts in a project, if nothing has been typed yet.
	case quickAddTo(Route)
	case details([TaskID])
	case project(String)
	case day(TaskDate, [TaskID])
	case move([TaskID])
	case under([TaskID])
	case turnIntoProject(TaskID)
	case newProjectFor([TaskID])
	case newProject(area: String?, parent: String?)
	case process
	case perspective(Perspective?)
	case attention
	case settings
	var id: Self { self }
}

/// Where each tab, and the iPad's columns, have got to.
@MainActor @Observable
final class Navigator {
	enum Tab: Hashable { case home, slot(Route) }
	var tab = Tab.home
	var paths: [Tab: [Route]] = [:]
	/// What the iPad's middle column lists.
	var route: Route? = .inbox
	/// The task in the iPad's details.
	var task: TaskID?
	/// True while the three columns are shown.
	var isWide = false
	/// A task to show once its list is there.
	var reveal: TaskID?
	/// Asked for from outside a screen. The sheet on top takes it.
	var requested: Sheet?
	/// Goes up when every sheet should close.
	private(set) var closing = 0

	func path(_ tab: Tab) -> Binding<[Route]> { Binding { self.paths[tab] ?? [] } set: { self.paths[tab] = $0 } }

	func go(_ route: Route) {
		closing += 1
		if isWide { self.route = route; task = nil; return }
		let here = paths[tab] ?? []
		if here.last == route { return }
		if here.isEmpty, tab == .slot(route) { return }
		if tab != .home, AppModel.shared.preferences.slots.contains(where: { $0.route == route }) { tab = .slot(route); paths[tab] = []; return }
		paths[tab] = here + [route]
	}
	func closeSheets() { closing += 1 }
	/// Projects renamed here, for the screens that were opened by the old path.
	private var moved: [String: String] = [:]
	func current(_ path: String) -> String { var at = path; while let to = moved[at] { at = to }; return at }
	func renamed(_ old: String, _ new: String) {
		moved[new] = nil
		moved[old] = new
		func fix(_ r: Route) -> Route { r == .project(old) ? .project(new) : r }
		if case .slot(let r) = tab { tab = .slot(fix(r)) }
		paths = Dictionary(paths.map { key, value in
			let k: Tab = if case .slot(let r) = key { .slot(fix(r)) } else { key }
			return (k, value.map(fix))
		}) { a, _ in a }
		route = route.map(fix)
	}
	/// The place is gone: nothing should go on showing it.
	func left(_ gone: Route) {
		for (tab, path) in paths { paths[tab] = path.filter { $0 != gone } }
		if route == gone { route = .inbox }
	}
}

struct PresentAction { var show: (Sheet) -> Void = { _ in }; func callAsFunction(_ s: Sheet) { show(s) } }
extension EnvironmentValues { @Entry var present = PresentAction() }

/// Lets what is inside open a sheet, and that sheet open another.
struct SheetHost: ViewModifier {
	@Environment(AppModel.self) private var model
	@State private var sheet: Sheet?
	func body(content: Content) -> some View {
		content
			.environment(\.present, PresentAction { sheet = $0 })
			.sheet(item: $sheet) { s in SheetContent(sheet: s).environment(model).modifier(SheetHost()) }
			.onChange(of: model.navigator.closing) { sheet = nil }
			.onChange(of: model.navigator.requested, initial: true) { _, wanted in
				// Only the one on top has no sheet of its own.
				guard let wanted, sheet == nil else { return }
				model.navigator.requested = nil
				sheet = wanted
			}
	}
}

struct SheetContent: View {
	let sheet: Sheet
	var body: some View {
		switch sheet {
		case .quickAdd: QuickAddView(into: nil)
		case .quickAddTo(let route): QuickAddView(into: route)
		case .details(let ids): NavigationStack { TaskDetails(ids: ids, isSheet: true) }.presentationDetents([.large])
		case .project(let path): NavigationStack { ProjectDetails(path: path, isSheet: true) }
		case .day(let field, let ids): DaySheet(field: field, ids: ids)
		case .move(let ids): MoveView(ids: ids)
		case .under(let ids): MoveUnderView(ids: ids)
		case .turnIntoProject(let id): ProjectForm(.turn(id))
		case .newProjectFor(let ids): ProjectForm(.move(ids))
		case .newProject(let area, let parent): ProjectForm(.new(area: area, parent: parent))
		case .process: ProcessInboxView()
		case .perspective(let p): PerspectiveEditor(original: p)
		case .attention: NavigationStack { AttentionView(isSheet: true) }
		case .settings: NavigationStack { SettingsView(isSheet: true) }
		}
	}
}
