import AppKit
import OffshootCore

public enum AppMenu {
    public static func make(for workspace: Workspace, chooseFolder: (target: AnyObject, action: Selector)? = nil, chooseWebsite: Selector? = nil) -> NSMenu {
        let main = NSMenu()

        @discardableResult
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }
        func own(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            item(title, action, key, modifiers, target: workspace)
        }
        /// A second shortcut for a command that is already in the menu.
        func hidden(_ item: NSMenuItem) -> NSMenuItem {
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
            return item
        }
        func find(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = item(title, #selector(NSTextView.performTextFinderAction(_:)), key, modifiers)
            item.tag = action.rawValue
            return item
        }

        menu("Offshoot", [
            item("About Offshoot", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            own("Claude API Key…", #selector(Workspace.enterClaudeKey)),
            own("TypeSafe API Key…", #selector(Workspace.enterTypeSafeKey)),
            .separator(),
            item("Hide Offshoot", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            item("Quit Offshoot", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("Note", [
            own("Find or Create…", #selector(Workspace.showSearch), "l"),
            hidden(own("Find or Create…", #selector(Workspace.showSearch), "o")),
            own("New", #selector(Workspace.newNote), "n"),
            own("Open Beside", #selector(Workspace.openBeside), "\r"),
            own("Open in This Pane", #selector(Workspace.openHere), "\r", [.command, .control]),
            own("Attach Highlight to Line", #selector(Workspace.quoteFromPage), "\r", [.command, .shift]),
            .separator(),
            own("Rename", #selector(Workspace.renameNote), "r"),
            own("Copy Link to Note", #selector(Workspace.copyLink), "c", [.command, .option]),
            own("Copy Link for Other Apps", #selector(Workspace.copyAppLink), "c", [.command, .option, .shift]),
            own("Topic…", #selector(Workspace.chooseTopic), "t", [.command, .shift]),
            own("Move to…", #selector(Workspace.chooseMove), "m", [.command, .shift]),
            own("Rename Topic…", #selector(Workspace.renameTopic)),
            own("Pin to Top", #selector(Workspace.togglePin)),
            own("Show in Finder", #selector(Workspace.showInFinder), "r", [.command, .shift]),
            own("Save", #selector(Workspace.save), "s"),
            own("Export as Markdown…", #selector(Workspace.exportMarkdown), "s", [.command, .shift]),
            own("Publish…", #selector(Workspace.publishNote)),
            own("Unpublish…", #selector(Workspace.unpublishNote)),
            own("Move to Trash", #selector(Workspace.trashNote), "\u{8}", [.command, .shift]),
            .separator(),
            own("Close Pane", #selector(Workspace.closePane), "w"),
        ] + (chooseFolder.map { [.separator(), item("Choose Notes Folder…", $0.action, target: $0.target)] } ?? [])
          + (chooseWebsite.flatMap { action in chooseFolder.map { [item("Choose Website Folder…", action, target: $0.target)] } } ?? []))
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            find("Find in Note…", .showFindInterface, "f"),
            find("Find Next", .nextMatch, "g"),
            find("Find Previous", .previousMatch, "g", [.command, .shift]),
            .separator(),
            own("Bold", #selector(Workspace.toggleBold)),
            own("Italic", #selector(Workspace.toggleItalic), "i"),
            own("Strikethrough", #selector(Workspace.toggleStrikethrough), "x", [.command, .option]),
            own("Add Link", #selector(Workspace.addLink), "k", [.command, .option]),
            .separator(),
            item("Correct Spelling Automatically", #selector(NSTextView.toggleAutomaticSpellingCorrection(_:))),
            item("Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:))),
        ])
        menu("Draft", [
            own("Iterate on Note", #selector(Workspace.iterate), "i", [.command, .shift]),
            own("Start Next Version", #selector(Workspace.startNextDraft), "i", [.command, .option]),
            own("Show Earlier Version of Draft", #selector(Workspace.showEarlierDraft)),
            own("Show Later Version of Draft", #selector(Workspace.showLaterDraft)),
            own("Move Lines Up", #selector(Workspace.moveLinesUp), "\u{F700}", [.command, .control]),
            own("Move Lines Down", #selector(Workspace.moveLinesDown), "\u{F701}", [.command, .control]),
            .separator(),
            own("Versions…", #selector(Workspace.showVersions), "e"),
            own("Next Version or Pane Below", #selector(Workspace.nextVersion), "j", .option),
            own("Previous Version or Pane Above", #selector(Workspace.previousVersion), "k", .option),
            own("Show Old Wording", #selector(Workspace.toggleWording)),
            own("Keep Only This Version", #selector(Workspace.keepVersion), "e", [.command, .shift]),
            .separator(),
            own("Fade or Bring Back", #selector(Workspace.fade), "f", [.command, .shift]),
            .separator(),
            own("Ask Me a Question", #selector(Workspace.askQuestion), "a", [.command, .shift]),
            own("Add to Change Log", #selector(Workspace.addToChangeLog), "l", [.command, .shift]),
            .separator(),
            own("Show or Hide Overflow", #selector(Workspace.toggleOverflow), "/", .option),
            own("Move Text to or from Overflow", #selector(Workspace.setAside), "x", [.command, .shift]),
        ])
        menu("Go", [
            own("Next Note", #selector(Workspace.selectNext), "j"),
            own("Previous Note", #selector(Workspace.selectPrevious), "k"),
            .separator(),
            own("Back", #selector(Workspace.goBack), "["),
            own("Forward", #selector(Workspace.goForward), "]"),
            own("Recent Notes", #selector(Workspace.showRecent), "p"),
            .separator(),
            own("Pane to the Left", #selector(Workspace.focusPreviousPane), "h", .option),
            own("Pane to the Right", #selector(Workspace.focusNextPane), "l", .option),
            hidden(own("Pane to the Left", #selector(Workspace.moveLeft), "h", [.option, .shift])),
            hidden(own("Pane to the Right", #selector(Workspace.moveRight), "l", [.option, .shift])),
            own("Pane Above", #selector(Workspace.moveUp), "k", [.option, .shift]),
            own("Pane Below", #selector(Workspace.moveDown), "j", [.option, .shift]),
            own("New Pane Beside", #selector(Workspace.splitBeside), "d"),
            own("New Pane Below", #selector(Workspace.splitBelow), "d", [.command, .shift]),
            .separator(),
            own("Next Link", #selector(Workspace.nextLink), "j", [.command, .control]),
            own("Previous Link", #selector(Workspace.previousLink), "k", [.command, .control]),
            own("Open Link", #selector(Workspace.openLink), "o", [.command, .shift]),
        ])
        let searches = SavedSearch.all().map { saved in
            let item = own(saved.title, #selector(Workspace.runSavedSearch), saved.key, saved.modifiers)
            item.representedObject = saved.searchString
            return item
        }
        // The app's own shortcuts come before those set in The Archive.
        let taken = main.items.flatMap { $0.submenu?.items ?? [] }
        for search in searches where taken.contains(where: { $0.keyEquivalent == search.keyEquivalent && $0.keyEquivalentModifierMask == search.keyEquivalentModifierMask }) { search.keyEquivalent = "" }
        if !searches.isEmpty { menu("Searches", searches) }
        let places = Listing.allCases.enumerated().map { index, place in
            let item = own(place.title, #selector(Workspace.showPlace), "\(index + 1)")
            item.representedObject = place.rawValue
            return item
        }
        menu("View", places + [
            own("Group by Topic", #selector(Workspace.toggleGrouping), "g", [.command, .option]),
            .separator(),
            own("Command Palette…", #selector(Workspace.showCommands), "p", [.command, .shift]),
            own("Hide Note List", #selector(Workspace.toggleList), "b"),
            hidden(own("Hide Note List", #selector(Workspace.toggleList), "b", .option)),
            own("Show Backlinks", #selector(Workspace.toggleBacklinks), "b", [.command, .option]),
            own("Show Linked Notes", #selector(Workspace.toggleLinked), "l", [.command, .option]),
            own("Put Quotes Behind Thoughts", #selector(Workspace.tuckQuotes)),
            own("Only My Sentences", #selector(Workspace.toggleGroups)),
            own("Only Current Thoughts", #selector(Workspace.toggleFaded)),
            own("Sort by Date Created", #selector(Workspace.sortByCreated), "1", [.command, .shift]),
            own("Sort by Last Change", #selector(Workspace.sortByModified), "2", [.command, .shift]),
            .separator(),
            own("Bigger Text", #selector(Workspace.biggerText), "="),
            own("Smaller Text", #selector(Workspace.smallerText), "-"),
            own("Default Text Size", #selector(Workspace.defaultText), "0"),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        menu("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        // macOS puts its search over all menu items in the Help menu.
        NSApplication.shared.helpMenu = menu("Help", [
            own("Keyboard Shortcuts", #selector(Workspace.showShortcuts), "/"),
            hidden(own("Keyboard Shortcuts", #selector(Workspace.showShortcuts), "?")), // macOS may open this menu instead
        ])
        return main
    }
}
