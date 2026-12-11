//
//  BatchInstallView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

@MainActor
final class BatchInstallModel: ObservableObject {
    enum ItemState: Equatable { case queued, installing, done, failed(String) }

    struct Item: Identifiable {
        let url: URL
        var selected = true
        var state: ItemState = .queued
        var id: URL { url }
    }

    @Published var items: [Item]
    @Published var isRunning = false

    init(urls: [URL]) {
        items = urls.map { Item(url: $0) }
    }

    var selectedCount: Int { items.filter(\.selected).count }

    func run() async {
        isRunning = true
        defer { isRunning = false }
        for index in items.indices where items[index].selected {
            items[index].state = .installing
            let url = items[index].url
            let result: Result<Void, Error> = await withCheckedContinuation { continuation in
                _ = AppManager.shared.install(.url(url), presentingViewController: UIGlass.topViewController()) { result in
                    continuation.resume(returning: result.map { _ in () })
                }
            }
            switch result {
            case .success: items[index].state = .done
            case .failure(let error): items[index].state = .failed(error.localizedDescription)
            }
            items[index].selected = false
        }
    }
}

struct BatchInstallView: View {
    @StateObject private var model: BatchInstallModel
    let onClose: () -> Void

    init(urls: [URL], onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: BatchInstallModel(urls: urls))
        self.onClose = onClose
    }

    var body: some View {
        NavigationView {
            ZStack {
                SideStoreBackground()
                ScrollView {
                    VStack(spacing: 10) {
                        Text(NSLocalizedString("SideStore installs the selected apps one after another. Each app uses an App ID, plus one per extension unless you remove them.", comment: ""))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        ForEach($model.items) { $item in row($item) }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(NSLocalizedString("Install Several", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button(NSLocalizedString("Close", comment: ""), action: onClose).disabled(model.isRunning)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SwiftUI.Button(String(format: NSLocalizedString("Install %d", comment: ""), model.selectedCount)) {
                        Task { await model.run() }
                    }
                    .disabled(model.isRunning || model.selectedCount == 0)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ item: Binding<BatchInstallModel.Item>) -> some View {
        HStack(spacing: 12) {
            status(item.wrappedValue.state, selected: item.wrappedValue.selected)
                .onTapGesture {
                    guard !model.isRunning, item.wrappedValue.state == .queued else { return }
                    item.wrappedValue.selected.toggle()
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.wrappedValue.url.lastPathComponent).font(.subheadline.weight(.semibold)).lineLimit(1)
                if case .failed(let message) = item.wrappedValue.state {
                    Text(message).font(.caption).foregroundColor(.red).lineLimit(3)
                }
            }
            Spacer()
        }
        .padding(12)
        .glassCard(cornerRadius: 16)
    }

    @ViewBuilder
    private func status(_ state: BatchInstallModel.ItemState, selected: Bool) -> some View {
        switch state {
        case .installing: ProgressView().frame(width: 26)
        case .done: Image(systemName: "checkmark.circle.fill").font(.title2).foregroundColor(.green)
        case .failed: Image(systemName: "xmark.octagon.fill").font(.title2).foregroundColor(.red)
        case .queued:
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundColor(selected ? .sideStorePrimary : .secondary)
        }
    }
}
#endif
