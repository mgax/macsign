import PDFKit
import SigningCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: SigningModel

    var body: some View {
        VStack(spacing: 0) {
            if let document = model.document {
                PageView(document: document)
            } else {
                ContentUnavailableView {
                    Label("Drop a PDF here", systemImage: "signature")
                } actions: {
                    Button("Open…") { model.chooseFile() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            controls.padding(12)
        }
        .frame(minWidth: 640, minHeight: 600)
        .navigationTitle(model.fileURL?.lastPathComponent ?? "MacSign")
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.open(url)
            return true
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if let document = model.document, document.pageCount > 1 {
                Stepper(value: $model.pageIndex, in: 0...document.pageCount - 1) {
                    Text("Page \(model.pageIndex + 1) of \(document.pageCount)").monospacedDigit()
                }
                .disabled(model.isSigning)
            }
            Spacer()
            if model.isSigning {
                ProgressView().controlSize(.small)
                Text("Signing…").foregroundStyle(.secondary)
            } else if let url = model.signedURL {
                Label("Signed", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if model.identities.isEmpty {
                Label("Plug in your token", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                Button("Refresh") { model.refreshIdentities() }
            } else {
                Picker("Certificate", selection: $model.selectedID) {
                    ForEach(model.identities) { identity in
                        Text(label(identity)).tag(Optional(identity.id))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(model.isSigning)
            }
            Button("Sign…") { model.sign() }
                .buttonStyle(.borderedProminent)
                .disabled(
                    model.document == nil || model.isSigning || model.selected == nil || model.selected!.isExpired)
        }
    }

    private func label(_ identity: TokenIdentity) -> String {
        guard let expires = identity.expires else { return identity.name }
        let date = expires.formatted(date: .abbreviated, time: .omitted)
        return "\(identity.name) (\(identity.isExpired ? "expired" : "expires") \(date))"
    }
}

/// One page, with a draggable preview of the stamp.
private struct PageView: View {
    @EnvironmentObject private var model: SigningModel
    let document: PDFDocument
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let page = model.pageSize
            let scale = max(
                0.05, min((geometry.size.width - 32) / page.width, (geometry.size.height - 32) / page.height))
            let shown = CGSize(width: page.width * scale, height: page.height * scale)
            ZStack(alignment: .bottomLeading) {
                if let page = document.page(at: model.pageIndex) {
                    Image(
                        nsImage: page.thumbnail(
                            of: CGSize(width: shown.width * 2, height: shown.height * 2), for: .cropBox)
                    )
                    .resizable()
                    .frame(width: shown.width, height: shown.height)
                    .shadow(radius: 3)
                }
                stamp(scale: scale)
            }
            .frame(width: shown.width, height: shown.height)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func stamp(scale: CGFloat) -> some View {
        let stamp = model.previewStamp
        let flip = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: stamp.size.height * scale)
        return Path(stamp.path)
            .transform(flip)
            .fill(.black)
            .frame(width: stamp.size.width * scale, height: stamp.size.height * scale)
            .background(Color.accentColor.opacity(0.12))
            .border(Color.accentColor)
            .contentShape(Rectangle())
            .offset(x: model.stampOrigin.x * scale, y: -model.stampOrigin.y * scale)
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { drag in
                        guard !model.isSigning else { return }
                        let start = dragStart ?? model.stampOrigin
                        dragStart = start
                        model.stampOrigin = CGPoint(
                            x: start.x + drag.translation.width / scale,
                            y: start.y - drag.translation.height / scale)
                        model.clampStamp()
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .help("Drag to position the stamp")
    }
}
