import Foundation

// Trying a theme on the system (docs/STUDIO.md "Try on system"): apply it now, remember
// what to go back to in state.json, and go back unless it's kept. A trial survives a
// crash: the record stays in state until something else is applied, and the app's next
// launch reverts it (`revertTrial`).

extension Paths {
    /// `~/.local/state/utheme/studio/.trial`: the Studio draft being tried, as a theme folder.
    /// Hidden, so it's never listed as an unsaved draft, and outside every theme dir.
    public var studioTrialDir: URL { studioDir.appendingPathComponent(".trial", isDirectory: true) }
}

extension Engine {
    /// The trial in progress, if any (also one left over by a crash).
    public var pendingTrial: TrialRecord? { state.trial }

    /// Applies a library theme on trial: no history, not installed, and recorded so
    /// `revertTrial` goes back to the theme from before the trial (the first one, when
    /// trials follow each other).
    @discardableResult
    public func tryTheme(_ themeID: String) throws -> ApplyReport {
        guard let theme = library.theme(themeID) else { throw UThemeError.notFound("no theme named “\(themeID)”") }
        return try withLock {
            let record = try trialRecord(id: theme.id, name: theme.name, draftID: nil)
            return try applyLocked(theme, only: nil, recordHistory: false, install: false, trial: record)
        }
    }

    /// Applies a Studio draft that isn't saved on trial. The draft is written to
    /// `Paths.studioTrialDir` (not its autosave folder, so autosaves can't change what's
    /// applied) and applied under the id it would be saved as. Trying it again after edits
    /// re-applies it and still goes back to the theme from before the first try.
    @discardableResult
    public func tryDraft(_ draft: ThemeDraft) throws -> ApplyReport {
        try withLock {
            let id = draft.saveID(paths: paths)
            let record = try trialRecord(id: id, name: draft.name, draftID: draft.id)
            let dir = paths.studioTrialDir
            try draft.write(to: dir)
            let t = try Theme.load(from: dir, origin: .user)
            let theme = Theme(id: id, directory: t.directory, origin: .user, palette: t.palette,
                              meta: t.meta, backgrounds: t.backgrounds, files: t.files)
            return try applyLocked(theme, only: nil, recordHistory: false, install: false, trial: record)
        }
    }

    /// Goes back to the theme from before the trial and forgets the trial. Returns nil when
    /// there's no trial. Call at launch too: a trial still recorded then was cut short.
    @discardableResult
    public func revertTrial() throws -> ApplyReport? {
        try withLock {
            var st = State.load(paths)
            guard let trial = st.trial else { return nil }
            guard let prev = trial.previous, let theme = library.theme(prev) else {
                st.trial = nil
                try st.save(paths)
                removeTrialFolder()
                throw UThemeError.notFound("couldn't go back after trying \(trial.name): “\(trial.previous ?? "")” is no longer in the library; pick a theme")
            }
            return try applyLocked(theme, only: nil, recordHistory: false, install: false, trial: nil)
        }
    }

    /// The record for a new trial (lock held). A trial that follows another keeps the first
    /// one's `previous`, so Revert goes back to what was there before any of them.
    func trialRecord(id: String, name: String, draftID: String?) throws -> TrialRecord {
        let st = State.load(paths)
        guard let previous = st.trial?.previous ?? st.current else {
            throw UThemeError.invalid("apply a theme first: a trial goes back to the theme you had before it")
        }
        return TrialRecord(themeID: id, name: name, previous: previous, draftID: draftID, startedAt: now())
    }

    func removeTrialFolder() {
        let dir = paths.studioTrialDir
        guard dir.standardizedFileURL.path.hasPrefix(paths.studioDir.standardizedFileURL.path + "/") else { return }
        try? FileManager.default.removeItem(at: dir)
    }
}
