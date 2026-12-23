import AppKit
import Pipeline
import Restore
import SwiftUI

/// A folder's screen: what was found, then how it is going, then where it went.
struct FolderView: View {
    let session: Session
    @Bindable var run: FolderRun

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 22, weight: .semibold))
                Text(subtitle).font(.mono(12)).foregroundStyle(.secondary)
                if run.isRunning {
                    ProgressView(value: overall).animation(.smooth, value: overall).padding(.top, 6)
                    Text("Keep OpenRestore open: the Mac stays awake until it's done.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let folder = run.plan?.destination ?? run.destination {
                HStack(spacing: 10) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text("Saved in \(folder.path(percentEncoded: false).abbreviatingHome)")
                        .font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if run.plan != nil {
                        Button("Change Folder", action: changeDestination).buttonStyle(Secondary())
                    }
                }
            }
            if let left = run.plan?.unreadable, !left.isEmpty {
                Label(left.count == 1 ? String(localized: "\(left[0].lastPathComponent) can't be opened and will be left out.")
                      : String(localized: "\(left.count) files can't be opened and will be left out."),
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 13)).foregroundStyle(Palette.accent)
                    .help(left.map(\.lastPathComponent).joined(separator: "\n"))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let plan = run.plan {
                        ForEach(plan.photos, id: \.url) { line($0.url, "\($0.width)×\($0.height)") }
                    } else {
                        ForEach(run.jobs) { job in line(job.source, status(job), isFailed: isFailed(job)) }
                    }
                }
                .padding(.vertical, 4)
            }
            .background(Palette.panel, in: .rect(cornerRadius: Palette.radius))
            .overlay(RoundedRectangle(cornerRadius: Palette.radius).stroke(Palette.hairline))
            Text("Originals are never changed, and nothing already in the folder is replaced.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(28)
    }

    private var title: String {
        if let plan = run.plan { return String(localized: "\(FolderView.photos(plan.photos.count)) in \(plan.source.lastPathComponent)") }
        if run.isStopping { return String(localized: "Stopping…") }
        if run.isRunning { return String(localized: "Restoring \(min(run.done + run.failed + 1, run.jobs.count)) of \(run.jobs.count)") }
        if run.waiting > 0 { return String(localized: "Stopped with \(run.waiting) to go") }
        return run.failed > 0 ? String(localized: "\(run.done) restored, \(run.failed) couldn't be") : run.done == 1 ? String(localized: "1 photo restored") : String(localized: "All \(run.done) photos restored")
    }

    private var subtitle: String {
        if run.plan != nil {
            return session.model.name + " · " + String(localized: "\(Inspector.duration(run.estimatedSeconds(model: session.model, size: session.size))) in total")
        }
        if run.isRunning {
            let left = run.secondsLeft.map { String(localized: "\(Inspector.duration($0)) left") }
            return [run.modelName, left].compactMap { $0 }.joined(separator: " · ")
        }
        return [run.modelName, String(localized: "\(run.done) of \(run.jobs.count) done")].compactMap { $0 }.joined(separator: " · ")
    }

    static func photos(_ count: Int) -> String { count == 1 ? String(localized: "1 photo") : String(localized: "\(count) photos") }

    private var overall: Double {
        (Double(run.done + run.failed) + run.progress) / Double(max(run.jobs.count, 1))
    }

    private func status(_ job: FolderQueue.Job) -> String {
        switch job.state {
        case .waiting: String(localized: "Waiting")
        case .running: run.progress.formatted(.percent.precision(.fractionLength(0)))
        case .done: String(localized: "Restored")
        case .failed(let why): why
        }
    }

    private func isFailed(_ job: FolderQueue.Job) -> Bool {
        if case .failed = job.state { true } else { false }
    }

    private func line(_ url: URL, _ detail: String, isFailed: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(url.lastPathComponent).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(detail).font(.mono(11)).foregroundStyle(isFailed ? Palette.accent : Color.secondary)
                .lineLimit(1).help(detail)
        }
        .padding(.horizontal, 14).frame(height: 30)
    }

    private func changeDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = run.plan?.source
        panel.prompt = String(localized: "Save Here")
        if panel.runModal() == .OK, let url = panel.url { run.choose(destination: url) }
    }
}

private extension String {
    /// The path as a person would say it. In the sandbox the home folder is not the one `~` stands for.
    var abbreviatingHome: String {
        let parts = split(separator: "/")
        return parts.count > 2 && parts[0] == "Users" ? "~/" + parts.dropFirst(2).joined(separator: "/") : self
    }
}
