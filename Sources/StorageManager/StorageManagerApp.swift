import StorageCore
import SwiftUI

@main
struct StorageManagerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Storage Manager", id: "main") {
            RootView().environment(model).frame(minWidth: 1040, minHeight: 660)
        }
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Analisar de novo") { model.scan() }.keyboardShortcut("r").disabled(model.phase == .scanning || model.busy != nil)
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .welcome: WelcomeView()
        case .scanning: ScanningView()
        case .ready: MainView()
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Screen.allCases, selection: $model.screen) { s in
                Label(s.rawValue, systemImage: s.icon).tag(s)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            Group {
                switch model.screen ?? .map {
                case .map: MapScreen()
                case .clean: CleanScreen()
                case .recommendations: RecommendationsScreen()
                case .system: SystemScreen()
                }
            }
            .safeAreaInset(edge: .bottom) { status }
            .navigationTitle((model.screen ?? .map).rawValue)
            .toolbar {
                Button("Analisar de novo", systemImage: "arrow.clockwise") { model.scan() }.disabled(model.busy != nil)
            }
        }
        .confirmationDialog(title, isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }),
                            titleVisibility: .visible, presenting: model.pending) { p in
            switch p.kind {
            case .deleteNode(let n):
                Button("Apagar permanentemente", role: .destructive) { model.remove(n, mode: .permanent) }
            case .emptyNode(let n):
                Button("Mover conteúdo para a Lixeira") { model.empty(n, mode: .trash) }
                Button("Apagar conteúdo permanentemente", role: .destructive) { model.empty(n, mode: .permanent) }
            case .deleteItems(let list):
                Button("Apagar \(list.count) itens", role: .destructive) { model.clean(list, mode: .permanent) }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { p in
            switch p.kind {
            case .deleteNode(let n): Text("\(n.path)\n\(n.size.gb), \(n.fileCount) arquivos. Não passa pela Lixeira e não dá para desfazer.")
            case .emptyNode(let n): Text("\(n.path)\n\(n.size.gb), \(n.fileCount) arquivos. A pasta continua no lugar, vazia.")
            case .deleteItems(let list): Text("Libera ao menos \(list.reduce(Int64(0)) { $0 + $1.privateSize }.gb) na hora. Não passa pela Lixeira e não dá para desfazer.")
            }
        }
    }

    private var title: String {
        switch model.pending?.kind {
        case .deleteNode(let n): "Apagar \(n.name) permanentemente?"
        case .emptyNode(let n): "Esvaziar \(n.name)?"
        case .deleteItems: "Apagar os itens marcados permanentemente?"
        case nil: ""
        }
    }

    @ViewBuilder private var status: some View {
        if let busy = model.busy {
            HStack { ProgressView().controlSize(.small); Text(busy); Spacer() }.padding(12).background(.bar)
        } else if let n = model.notice {
            HStack(spacing: 10) {
                Image(systemName: n.isError ? "exclamationmark.triangle" : "checkmark.circle")
                Text(n.text).lineLimit(3)
                Spacer()
                if n.showTrash { Button("Abrir Lixeira") { model.openTrash() } }
                Button("Fechar") { model.notice = nil }
            }
            .padding(12).background(.bar)
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var granted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Veja para onde vai o seu espaço").font(.largeTitle.weight(.semibold))
            Text("A análise só lê nomes, tamanhos e datas. Nada sai do seu Mac, e nada é apagado sem você pedir.")
                .foregroundStyle(.secondary)
            if granted {
                Label("Acesso Total ao Disco ativo", systemImage: "checkmark.circle")
            } else {
                Text("Para enxergar os Dados do Sistema, ative o Storage Manager em Acesso Total ao Disco. Sem isso, o macOS esconde parte das pastas e pode pedir permissão várias vezes.")
            }
            HStack {
                Button(granted ? "Analisar disco" : "Analisar sem acesso total") { model.scan() }
                    .modifier(Prominent(on: granted))
                if !granted {
                    Button("Já ativei, reabrir o app") { model.relaunch() }
                    Button("Abrir Ajustes") { model.openPrivacySettings() }.buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { granted = model.hasFullAccess }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in granted = model.hasFullAccess }
    }
}

private struct Prominent: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
    }
}

struct ScanningView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Analisando o disco").font(.title.weight(.semibold))
            ProgressView().progressViewStyle(.linear)
            Text("\(model.progress.files.formatted(.number.locale(Locale(identifier: "pt_BR")))) arquivos, \(model.progress.bytes.gb)").monospacedDigit()
            Text(model.progress.current).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Button("Cancelar") { model.cancelScan() }
        }
        .frame(width: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
