import Foundation
import Testing
@testable import PuristCore

@Suite struct NoteFinderTests {
	let files = ["Inbox.md", "Notes/Deep/Plan.md", "Notes/Plan.md", "Work/Plan.md", "Work/Tasks.md", "Files/Map.pdf", "Notes/v1.2 ideas.md", "Notes/Cafe\u{301}.md"]
	func find(_ t: String, from: String = "Inbox.md") -> String? { NoteFinder.find(t, from: from, among: files) }

	@Test func aNameAloneIsFoundInAnyFolder() {
		#expect(find("Tasks") == "Work/Tasks.md")
		#expect(find("tasks#Heading") == "Work/Tasks.md")
		#expect(find("Tasks.md") == "Work/Tasks.md")
		#expect(find("asks") == nil)
	}
	@Test func theOneBesideTheTaskComesFirstThenTheShortest() {
		#expect(find("Plan") == "Work/Plan.md")
		#expect(find("Plan", from: "Notes/Deep/Other.md") == "Notes/Deep/Plan.md")
		#expect(find("Deep/Plan") == "Notes/Deep/Plan.md")
		#expect(find("Notes/Plan") == "Notes/Plan.md")
	}
	@Test func otherFilesDotsAndAccents() {
		#expect(find("Map.pdf") == "Files/Map.pdf")
		#expect(find("v1.2 ideas") == "Notes/v1.2 ideas.md")
		#expect(find("Caf\u{e9}") == "Notes/Cafe\u{301}.md")
	}
	@Test func headingsAndRelativeLinks() {
		#expect(find("#Later", from: "Work/Tasks.md") == "Work/Tasks.md")
		#expect(find("../Notes/Plan.md", from: "Work/Tasks.md") == "Notes/Plan.md")
		#expect(find("./Plan.md", from: "Work/Tasks.md") == "Work/Plan.md")
	}
	@Test func listsFilesButNotHiddenFolders() throws {
		let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		defer { try? FileManager.default.removeItem(at: vault) }
		for p in ["A.md", "In/B c.md", ".obsidian/D.md"] {
			let file = vault.appendingPathComponent(p)
			try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
			try Data().write(to: file)
		}
		let found = NoteFinder.files(in: vault.path)
		#expect(found.sorted() == ["A.md", "In/B c.md"])
	}
}
