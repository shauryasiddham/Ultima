import SwiftUI
import UltimaCore
import DesignSystem

/// Settings sections for snippets and custom commands: a short list plus a sheet to add or edit one.

struct SnippetsSection: View {
    let store: ListStore<Snippet>
    @State private var items: [Snippet] = []
    @State private var editing: Snippet?

    var body: some View {
        Section {
            ForEach(items) { s in
                EditableRow(title: s.name, detail: s.keyword.isEmpty ? nil : s.keyword,
                            edit: { editing = s }, remove: { store.remove(id: s.id); reload() })
            }
            Button("Add Snippet…") { editing = Snippet(name: "", text: "") }
        } header: {
            Text("Snippets")
        } footer: {
            Text("Type “snip ” in the command bar, or just the snippet's name, then Return to paste it. {date}, {time} and {clipboard} are filled in for you.")
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: reload)
        .sheet(item: $editing) { s in
            SnippetEditor(snippet: s) { saved in
                if let saved { store.upsert(saved); reload() }
                editing = nil
            }
        }
    }

    private func reload() { items = store.items }
}

struct SnippetEditor: View {
    @State var snippet: Snippet
    let done: (Snippet?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(snippet.name.isEmpty ? "New Snippet" : snippet.name).font(.headline)
            Form {
                TextField("Name", text: $snippet.name)
                TextField("Keyword (optional)", text: $snippet.keyword)
            }
            .formStyle(.columns)
            TextEditor(text: $snippet.text)
                .font(.body.monospaced())
                .frame(minHeight: 140)
                .scrollContentBackground(.hidden)
                .padding(Space.s)
                .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.selection.opacity(0.5)))
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") { done(snippet) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(snippet.name.trimmingCharacters(in: .whitespaces).isEmpty || snippet.text.isEmpty)
            }
        }
        .padding(Space.l)
        .frame(width: 460)
    }
}

struct CustomCommandsSection: View {
    let store: ListStore<CustomCommand>
    @State private var items: [CustomCommand] = []
    @State private var editing: CustomCommand?

    var body: some View {
        Section {
            ForEach(items) { c in
                let problems = c.problems.count
                EditableRow(title: c.name,
                            detail: problems > 0 ? "\(problems) line\(problems == 1 ? "" : "s") not understood" : "\(c.parsed.count) steps",
                            warning: problems > 0,
                            edit: { editing = c }, remove: { store.remove(id: c.id); reload() })
            }
            Button("Add Command…") { editing = CustomCommand(name: "", script: "") }
        } header: {
            Text("Custom Commands")
        } footer: {
            Text("Write one step per line in plain words, like “open Safari”, “quit Slack”, “turn on dark mode”, “wait 2 seconds”. Then find it in the command bar by name.")
                .font(Typography.caption)
                .foregroundStyle(Palette.textTertiary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: reload)
        .sheet(item: $editing) { c in
            CustomCommandEditor(command: c) { saved in
                if let saved { store.upsert(saved); reload() }
                editing = nil
            }
        }
    }

    private func reload() { items = store.items }
}

struct CustomCommandEditor: View {
    @State var command: CustomCommand
    let done: (CustomCommand?) -> Void

    static let examples = """
    Examples:
    open Safari · open github.com · open ~/Downloads
    quit Slack · hide Music · wait 2 seconds
    turn on dark mode · turn off wifi · toggle bluetooth · mute
    copy Hello there · search the web for swift · lock · sleep
    run say hello   (runs a shell command; use with care)
    """

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(command.name.isEmpty ? "New Command" : command.name).font(.headline)
            TextField("Name (what you'll type in the command bar)", text: $command.name)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $command.script)
                .font(.body.monospaced())
                .frame(minHeight: 150)
                .scrollContentBackground(.hidden)
                .padding(Space.s)
                .background(RoundedRectangle(cornerRadius: Radius.row).fill(Palette.selection.opacity(0.5)))
            let problems = command.problems
            if problems.isEmpty {
                Text(Self.examples)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(problems.enumerated()), id: \.offset) { _, p in
                        Label("“\(p.line)”: \(p.message)", systemImage: "exclamationmark.triangle.fill")
                            .font(Typography.caption)
                            .foregroundStyle(Palette.warning)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { done(nil) }.keyboardShortcut(.cancelAction)
                Button("Save") { done(command) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(command.name.trimmingCharacters(in: .whitespaces).isEmpty || command.parsed.isEmpty)
            }
        }
        .padding(Space.l)
        .frame(width: 500)
    }
}

struct EditableRow: View {
    let title: String
    var detail: String? = nil
    var warning = false
    let edit: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            Text(title)
            if let detail {
                Text(detail)
                    .font(Typography.caption)
                    .foregroundStyle(warning ? Palette.warning : Palette.textTertiary)
            }
            Spacer()
            Button("Edit", action: edit).buttonStyle(.borderless)
            Button(action: remove) {
                Image(systemName: "minus.circle.fill").foregroundStyle(Palette.textTertiary)
            }
            .buttonStyle(.plain)
        }
    }
}
