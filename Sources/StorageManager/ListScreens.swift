import StorageCore
import SwiftUI

struct ItemRow<Trailing: View>: View {
    @Environment(AppModel.self) private var model
    let item: Recommendation
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(model.isRunning(item) ? "App aberto agora. Feche para limpar. \(item.reason)" : item.reason)
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .help(item.path)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.size.gb).monospacedDigit()
                // Clones do APFS dividem o espaço com outra cópia, então apagar um só libera menos.
                if item.privateSize < item.size * 9 / 10 {
                    Text("libera ao menos \(item.privateSize.gb)").font(.caption).foregroundStyle(.secondary)
                }
            }
            trailing
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Ver no mapa") { model.showOnMap(item.path) }
            if let n = model.root?.descend(item.path) { NodeMenu(node: n) }
        }
    }
}

/// Tudo que volta sozinho, em uma ação.
struct CleanScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let list = model.cleanable, chosen = model.cleanSelection
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.privateSize }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(bytes.gb) para limpar").font(.largeTitle.weight(.semibold))
                    Text("Caches e builds que voltam sozinhos. Projetos editados nos últimos 14 dias ficam de fora.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Apagar de vez…") { model.pending = Pending(kind: .deleteItems(chosen)) }
                    .controlSize(.large).help("Libera o espaço na hora. Não dá para desfazer.")
                Button("Limpar tudo") { model.clean(chosen, mode: .trash) }
                    .buttonStyle(.borderedProminent).controlSize(.large).help("Move os itens marcados para a Lixeira.")
            }
            .disabled(chosen.isEmpty || model.busy != nil)
            .padding(20)
            Divider()
            if list.isEmpty {
                ContentUnavailableView("Nada para limpar", systemImage: "checkmark.circle", description: Text("Não há itens seguros acima de 20 MB."))
            } else {
                List(list) { item in
                    HStack(spacing: 10) {
                        Toggle("Incluir \(item.title)", isOn: Binding(
                            get: { !model.excluded.contains(item.id) && !model.isRunning(item) },
                            set: { if $0 { model.excluded.remove(item.id) } else { model.excluded.insert(item.id) } }))
                            .labelsHidden().disabled(model.isRunning(item))
                        ItemRow(item: item) { EmptyView() }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .onAppear { model.refreshRunning() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshRunning() }
    }
}

struct RecommendationsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(StorageCore.Kind.allCases) { cat in
                let list = model.items.filter { $0.category == cat }
                Section {
                    if list.isEmpty { Text("Nada encontrado aqui.").foregroundStyle(.secondary) }
                    ForEach(list) { item in ItemRow(item: item) { action(item) } }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(cat.label).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                            Spacer()
                            Text(list.reduce(Int64(0)) { $0 + $1.size }.gb).monospacedDigit().foregroundStyle(.primary)
                        }
                        Text(cat.explanation).font(.callout)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear { model.refreshRunning() }
    }

    @ViewBuilder private func action(_ item: Recommendation) -> some View {
        switch item.action {
        case .trash:
            Button("Mover para a Lixeira") { model.remove(item) }.disabled(model.busy != nil || model.isRunning(item))
        case .openTrash:
            Button("Abrir Lixeira") { model.openTrash() }
        case .command(let cmd):
            Button("Copiar comando") {
                model.copy(cmd)
                model.notice = Notice(text: "Comando copiado: \(cmd)", isError: false)
            }
            .help(cmd)
        }
    }
}

struct SystemScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let o = model.overview {
            let top = Double(o.items.first?.size ?? 1)
            List {
                Section {
                    ForEach(o.items) { i in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(i.title).fontWeight(.medium)
                                Spacer()
                                Text(i.size.gb).monospacedDigit()
                            }
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 3).fill(Verdict.system.color)
                                    .frame(width: max(3, g.size.width * Double(i.size) / top))
                            }
                            .frame(height: 6)
                            .accessibilityHidden(true)
                            Text(i.detail).font(.callout).foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline) {
                                Text(i.advice).font(.callout)
                                Spacer()
                                if let p = i.path { Button("Ver no mapa") { model.showOnMap(p) }.buttonStyle(.link) }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("O que compõe os Dados do Sistema").font(.title2.weight(.semibold)).foregroundStyle(.primary)
                        Text("A Apple não publica a conta exata, então o total pode diferir do mostrado em Ajustes.").font(.callout)
                        if o.cloneOverlap > 0 {
                            Text("\(o.cloneOverlap.gb) aparecem mais de uma vez porque o APFS guarda cópias idênticas uma só vez.").font(.callout)
                        }
                        if !model.hasFullAccess {
                            Button("Dar Acesso Total ao Disco para identificar mais") { model.openPrivacySettings() }.padding(.top, 4)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }
}
