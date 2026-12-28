import Foundation
import Testing
@testable import PuristCore

@Suite struct LauncherTests {
	@Test func neverReopensObsidian() {
		let obsidian = URL(fileURLWithPath: "/Applications/Obsidian.app"), edit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
		#expect(Launcher.reopenable("com.apple.TextEdit", edit) == edit)
		#expect(Launcher.reopenable("md.obsidian", obsidian) == nil)
		#expect(Launcher.reopenable("md.obsidian", edit) == nil)
		#expect(Launcher.reopenable("other", obsidian) == nil)
		#expect(Launcher.reopenable(nil, edit) == nil)
		#expect(Launcher.reopenable("com.apple.TextEdit", nil) == nil)
	}
}
