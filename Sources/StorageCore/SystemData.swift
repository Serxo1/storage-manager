import Foundation

public struct SystemItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let size: Int64
    public let detail: String
    public let advice: String
    public let path: String?
}

public struct Overview: Sendable {
    public let items: [SystemItem]
    /// Espaço que o APFS cobra e a varredura não alcançou.
    public let unaccounted: Int64
    /// Excesso causado por clones, contados uma vez por cópia na varredura.
    public let cloneOverlap: Int64
    public var total: Int64 { items.reduce(0) { $0 + $1.size } }
}

public enum SystemData {
    /// A Apple não publica a fórmula de "Dados do Sistema"; esta é a composição por local.
    public static func build(root: Node, disk: DiskInfo?, denied: Int, fullAccess: Bool = false, home: String = NSHomeDirectory()) -> Overview {
        var items: [SystemItem] = []
        func add(_ id: String, _ title: String, _ size: Int64, _ detail: String, _ advice: String, _ path: String? = nil) {
            if size >= 50_000_000 { items.append(SystemItem(id: id, title: title, size: size, detail: detail, advice: advice, path: path)) }
        }
        func node(_ path: String, _ title: String, _ detail: String, _ advice: String) {
            if let n = root.descend(path) { add(path, title, n.size, detail, advice, path) }
        }

        let seen = root.size
        let data = disk?.used("Data") ?? seen
        let gap = data - seen

        if let disk {
            let snaps = disk.snapshots.isEmpty ? "" : " Há \(disk.snapshots.count) snapshot(s) local(is) no disco."
            add("vol.preboot", "Preboot", disk.used("Preboot"),
                "Arquivos de inicialização e componentes do macOS. Cresce enquanto uma atualização está preparada.",
                "Instale a atualização pendente ou reinicie. Não apague à mão: o Mac pode não iniciar.")
            add("vol.vm", "Memória virtual", disk.used("VM"),
                "Swap: memória que não coube na RAM.", "Diminui ao reiniciar ou ao fechar apps pesados.")
            add("vol.recovery", "Recuperação", disk.used("Recovery"),
                "Sistema de emergência para reinstalar o macOS.", "Mantenha.")
            add("gap", "Não identificado", max(0, gap),
                "O APFS cobra este espaço, mas a varredura não o alcançou: pastas sem permissão (\(denied)), snapshots ou metadados." + snaps,
                fullAccess ? "O acesso total já está ativo. O que resta fica em áreas que só o macOS lê; reiniciar ou concluir uma atualização pode reduzir."
                    : "Dê Acesso Total ao Disco e analise de novo. O que restar pertence a pastas exclusivas do sistema.")
        }

        let lib = home + "/Library"
        let named: [(String, String, String, String)] = [
            ("Application Support", "Dados de apps", "Bancos de dados, perfis e arquivos internos dos apps.", "Remova pelo próprio app, ou desinstale os que não usa."),
            ("Containers", "Dados de apps em sandbox", "Cada app da App Store guarda tudo aqui, inclusive mídia de mensageiros.", "Abra a pasta no mapa para ver qual app pesa mais."),
            ("Group Containers", "Dados compartilhados entre apps", "Arquivos usados por apps do mesmo desenvolvedor.", "Limpe dentro do app dono."),
            ("Caches", "Caches de apps", "Arquivos temporários recriáveis.", "Veja os itens seguros em Recomendações."),
            ("Developer", "Ferramentas de desenvolvimento", "Xcode e simuladores do usuário.", "Veja os itens em Recomendações."),
        ]
        var covered: Int64 = 0
        for (name, title, detail, advice) in named {
            if let n = root.descend(lib + "/" + name) { covered += n.size }
            node(lib + "/" + name, title, detail, advice)
        }
        if let n = root.descend(lib) {
            add(lib, "Resto da Biblioteca", n.size - covered, "Mail, Mensagens, preferências e outros dados do usuário.", "Limpe dentro de cada app.", lib)
        }
        if let h = root.descend(home) {
            add("hidden", "Pastas ocultas da sua conta", h.children.filter { $0.name.hasPrefix(".") }.reduce(0) { $0 + $1.size },
                "Ferramentas de terminal, como npm, Cargo e editores, guardam dados em pastas com ponto no nome.",
                "Boa parte aparece em Recomendações.", home)
        }
        node("/private/var/folders", "Temporários do sistema", "Caches e temporários criados por apps em execução.", "O macOS limpa ao reiniciar.")
        let folders = root.descend("/private/var/folders")?.size ?? 0
        if let n = root.child("private") {
            add("/private", "Bancos e logs do sistema", n.size - folders, "Índices, logs e memória do sistema em /private.", "O macOS administra sozinho.", "/private")
        }
        node("/Library", "Biblioteca do sistema", "Suporte de apps, drivers e ferramentas para todos os usuários.", "Use o desinstalador de cada app.")
        node("/System/Library/AssetsV2", "Recursos baixados pelo macOS", "Modelos de IA, vozes, dicionários e simuladores baixados.", "Remova vozes, idiomas e simuladores nos Ajustes e no Xcode.")
        node("/macOS Install Data", "Atualização do macOS em preparo", "Arquivos de uma atualização baixada.", "Conclua a atualização em Ajustes; o macOS remove depois.")
        node("/opt", "Homebrew e similares", "Ferramentas globais de terminal.", "Rode brew cleanup e brew autoremove.")
        node("/usr/local", "Ferramentas em /usr/local", "Programas de terminal instalados para todos.", "Use o desinstalador de cada ferramenta.")

        return Overview(items: items.sorted { $0.size > $1.size }, unaccounted: max(0, gap), cloneOverlap: max(0, -gap))
    }
}
