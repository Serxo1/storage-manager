# Storage Manager

App nativo para macOS 15+ que mostra para onde vai o espaço do disco e recomenda o que limpar.

    scripts/build-app.sh                  # gera build/Storage Manager.app
    swift test                            # testes, só em pastas temporárias
    SM_TRASH_TEST=1 swift test            # inclui o teste com a Lixeira real
    swift run -c release storagectl       # relatório no terminal, somente leitura

- `Sources/StorageCore`: varredura, regras (`Classifier`), Dados do Sistema e remoção (`Remover`).
- `Sources/StorageManager`: interface em SwiftUI.

Toda remoção passa por `RemovalGuard`, que recusa locais protegidos. Uma regra nova de limpeza entra em `Classifier.knownCaches`.
