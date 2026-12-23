# Storage Manager

App nativo para macOS que mostra para onde vai o espaço do seu disco, inclusive os misteriosos "Dados do Sistema", e recomenda o que limpar.

## O que ele faz

- **Mapa:** o disco inteiro em blocos proporcionais ao tamanho. A cor diz o que você pode fazer com cada item: volta sozinho, vale revisar, é seu ou é do sistema.
- **Limpeza:** reúne caches, dependências e builds que as ferramentas recriam, e limpa com um botão.
- **Recomendações:** separa o que é regenerável, o que está parado há meses e o que é instalação global (Rust, Node, Homebrew, Docker).
- **Dados do Sistema:** divide esse espaço por origem e explica o que fazer com cada parte.
- **Clique direito:** mover para a Lixeira, esvaziar pasta ou apagar permanentemente.

A análise só lê nomes, tamanhos e datas, e nada sai do seu Mac.

## Instalar

Requer macOS 15 ou mais novo e Xcode com Swift 6. Ainda não há versão pronta para baixar.

```bash
git clone https://github.com/Serxo1/storage-manager.git
cd storage-manager
scripts/build-app.sh
```

O app fica em `build/Storage Manager.app`. Mova para Aplicativos e ative-o em Ajustes > Privacidade e Segurança > Acesso Total ao Disco para ver as pastas que o macOS esconde.

Sem um certificado Apple Development, o app recebe uma assinatura local, e o macOS pode pedir a permissão de novo a cada compilação.

## Segurança

O app só remove o que você pede. Toda remoção passa por `RemovalGuard`, que recusa locais protegidos, como `Library` e `.ssh`, e itens que mudaram desde a análise. "Apagar permanentemente" não tem volta. O projeto é novo: confira a lista antes de limpar.

## Desenvolvimento

```bash
swift test                          # só usa pastas temporárias
SM_TRASH_TEST=1 swift test          # inclui o teste com a Lixeira real
swift run -c release storagectl     # relatório no terminal, somente leitura
```

- `Sources/StorageCore`: varredura, regras (`Classifier`), Dados do Sistema e remoção (`Remover`).
- `Sources/StorageManager`: interface em SwiftUI.

Uma regra nova de limpeza entra em `Classifier.knownCaches`.

## Licença

[MIT](LICENSE)
