# Sépia

[Português](README.md) · [English](README.en.md)

Leitor, biblioteca e editor de Markdown feito em Flutter. O Sépia foi pensado para quem quer guardar textos, editar sem trocar de ferramenta e depois deixar a interface desaparecer para simplesmente ler.

> **Esta branch é a Sépia Lite** — o mesmo app, offline igual, num APK menor: sem a pilha de voz neural on-device (só a voz do sistema). Diferenças completas na tabela [Sépia e Sépia Lite](#sépia-e-sépia-lite).

## O que já funciona

### Ler
- modo leitura que bloqueia edição, usa controles compactos e permite ocultá-los automaticamente;
- fonte Merriweather e tema Sépia como padrão;
- **quinze famílias de leitura empacotadas** — Merriweather (a de sempre), Merriweather (2017), Newsreader, Merriweather Sans, Literata, Lora, Bitter, Source Serif 4, EB Garamond, Atkinson Hyperlegible, Inter, Roboto Mono, JetBrains Mono, Charis e Alegreya — cada uma pré-visualizada na própria letra no seletor;
- **dezesseis paletas de leitura** divididas em claras (Papel, Pergaminho, Creme, Cinza, Menta, Céu, Rosa suave, Oliva) e escuras (Sépia, Artifact, Noite, Tinta, Solarizado, Nord, AMOLED, Carvão);
- fonte, tamanho, entrelinha, largura, fundo e texto configuráveis;
- marcadores ancorados ao trecho do texto, não à posição de rolagem — não escorregam quando o documento muda de tamanho;
- Markdown completo: títulos, ênfase, riscado, listas, listas de tarefas, citações aninhadas, tabelas com alinhamento, links (inclusive por referência), imagens, notas de rodapé e blocos de código;
- visualizador dedicado para código, com numeração de linhas, separado do leitor de prosa;
- prévia de arquivos `.html`, com o código a um toque de distância;
- documentos grandes virtualizados: só o que está na tela é construído.

### Ouvir
- leitura em voz alta, com escolha do capítulo (`#`/`##`) por onde começar, "continuar de onde parei", pausa, avanço de trecho e controle de velocidade;
- o texto rola acompanhando a voz;
- opções de voz:
  - **voz do sistema** — ultra leve, usa o que o Android ou o navegador já tem, nada para baixar;
  - **Supertonic 2 / 3** (~252 / 381 MiB) — vozes M1 e M2, modelos originais opcionais; a versão 3 M2 é recomendada e a 2 exige menos processamento;
  - **Supertonic 3 INT8** (~145 MB) — vozes M1, M2, F1 e F2 em um pacote local menor;
  - **Piper** (~80 MB) — alternativa neural menor, com qualidade de pronúncia variável;
  - **Kokoro** (~400 MB) — mais natural, para quem tem espaço e memória sobrando;
- **resumo e chat por IA (opcional)** — pelo menu `...` de um documento ou pelo botão de IA no modo leitura, resume no idioma do sistema operacional, com o Gemini usando sua própria chave ou com um modelo local baixado no aparelho (Liquid LFM3-1.7B, Qwen3.5-0.8B ou Liquid LFM2.5-350M); nasce desligado, o Gemini pede autorização explícita e o resumo fica salvo e sincronizado, sem reenviar o arquivo ao reabrir. Da tela de resumo abre um mini chat salvo por documento para perguntar sobre o texto — inclusive referenciando um trecho marcado na leitura. A IA é instruída a admitir quando não sabe; nesse caso ela pode pedir contexto adicional, e você anexa o **resumo** de outros documentos (nunca o texto inteiro; resumo faltante é gerado antes e fica salvo). Na Lite só o Gemini, sem dependência nova;
- **voz por API ou servidor** — Azure Speech, ElevenLabs ou Supertonic 3 e tiny-voca no seu servidor Sépia, também na Lite; chave própria, autorização explícita e prévia antes de aplicar. Veja [TTS remoto](docs/TTS-REMOTO.md);
- o painel de voz do leitor permite prévia e ajustes por documento, com opção de seguir as configurações globais;
- as vozes neurais locais rodam offline no próprio aparelho via sherpa-onnx: nenhum texto sai do dispositivo, sem API e sem chave;
- vozes baixadas sob demanda, com progresso, cancelamento, retomada de download interrompido e remoção; o download continua se você fechar as configurações e fica visível na biblioteca;
- a sintaxe do Markdown não é lida em voz alta — tabelas viram texto, código e diagramas são pulados.

Veja também a [pesquisa de modelos leves de voz para PT-BR](docs/TTS-MODELOS-LEVES.md).

### Escrever
- editor responsivo com atalhos para títulos, negrito, itálico, citações, listas, links e código;
- desfazer/refazer por sessão via interface, `Ctrl/Cmd+Z`, `Ctrl+Y` ou `Ctrl/Cmd+Shift+Z`;
- documentos grandes editados por partes, seguindo os capítulos do próprio texto, para a digitação não travar — o arquivo salvo continua inteiro;
- separador de capítulos com toggle global no menu de edição: ativa/desativa a edição por seção para todos os documentos grandes;
- navegação por capítulos no modo leitura: botão ao lado do ouvir que abre um picker de capítulos para pular direto ao trecho desejado;
- syntax highlighting para Dart, JavaScript, TypeScript, JSON, YAML, HTML, CSS, Python, Java, Kotlin, Swift, shell, SQL e XML.

### Atalhos no desktop

No macOS, use **⌘** no lugar de **Ctrl**.

- **Biblioteca.** **Ctrl+F** foca a busca, **Ctrl+N** cria um documento e **Ctrl+O** importa arquivos.
- **Editor e visualizador.** **Ctrl+F** busca no documento, **Ctrl+S** salva e **Ctrl+B** / **Ctrl+I** aplicam negrito e itálico no editor Markdown.
- **Modo leitura.** **Ctrl+Enter** entra ou sai da leitura, **Ctrl+B** marca o trecho, **Ctrl+Shift+B** abre os marcadores e **F4** mostra a barra.
- **Busca aberta.** **Enter** ou **F3** vai à próxima ocorrência. Com **Shift**, volta à anterior. **Esc** fecha a busca.

### Guardar
- biblioteca local com busca, favoritos, pastas, subpastas e contagem de palavras;
- criação de `.md` e `.txt` na raiz ou dentro de uma pasta;
- renomeação e movimentação entre pastas e de volta à raiz;
- importação múltipla, por arrastar e soltar no navegador ou de pastas inteiras, preservando a hierarquia, com limite de 5 MB por arquivo;
- arquivos que não são texto (`.docx`, `.pdf`, imagens) são recusados mesmo se renomeados — a checagem é nos bytes, não na extensão;
- exclusão de pastas com confirmação, levando junto subpastas e documentos;
- sincronização opcional com um servidor próprio, com puxar-para-atualizar na biblioteca;
- persistência local e exportação do arquivo original pela caixa de diálogo "salvar" do sistema, direto para a pasta Downloads, sem pedir permissão de armazenamento.

### Em qualquer lugar
- tema Material 3 claro, escuro, AMOLED ou do sistema, com fundos claro e escuro personalizados;
- opção para a leitura seguir integralmente as cores do app ou usar sua própria paleta;
- interface localizada em português do Brasil e inglês, com opção de seguir o sistema;
- tamanho da interface ajustável por barra, somando-se à escala de fonte do próprio sistema;
- aviso de nova versão ao abrir, com link direto para o APK da arquitetura do aparelho — nada é baixado nem instalado sem você escolher;
- versões web, Android, iOS e desktop Linux (x86_64) a partir da mesma base Flutter (as vozes neurais locais são das versões nativas; no Linux, só as vozes remotas foram validadas).

## Sépia e Sépia Lite

Cada Release traz **duas** builds Android do mesmo app:

| | **Sépia** (`sepia-<versão>-android-*.apk`) | **Sépia Lite** (`sepia-lite-<versão>-android-*.apk`) |
|---|---|---|
| Foco | completo | mesmo app, APK menor |
| Tamanho do APK `arm64` (por ABI) | ~48 MB | ~25 MB |
| Voz neural (Supertonic / Piper / Kokoro, on-device) | sim, via `sherpa_onnx` (~26 MB de libs nativas) | **não** — voz do sistema e TTS remoto |
| Voz do sistema (Android/navegador) | sim | sim |
| TTS por API ou servidor | sim | sim, sem modelos neurais locais |
| Fontes, temas e as 16 paletas de leitura | idênticas nos dois, **empacotadas** (offline) | ← |
| Editor, marcadores, navegação por capítulos | sim | sim |
| Resumo por IA (Gemini, chave própria) | sim | sim, sem dependência nova |
| Resumo por IA local (modelo baixado) | sim | não |
| Chat por IA sobre o documento (Gemini) | sim | sim, sem dependência nova |
| Chat por IA local (modelo baixado) | sim | não |
| Sincronização com servidor próprio | sim | sim |
| Aviso de nova versão | aponta para os APKs `sepia-*` | aponta para os APKs `sepia-lite-*` |
| `applicationId` | `dev.elias.sepia_reader` | `dev.elias.sepia_reader.lite` (as duas convivem no mesmo aparelho) |
| Minificação R8 / *shrink* de recursos | não | sim |

Em resumo: o Lite é o Sépia inteiro — mesma UI, mesmas fontes offline, mesmo
sync — **sem a pilha de voz neural on-device**, que responde por quase toda a
diferença de tamanho. Use o Lite se não precisa dos modelos neurais no aparelho e quer o
APK menor.

## Roadmap

- **IA para ajudar a escrever e revisar** — usar o mesmo provedor configurado
  (Gemini com chave própria ou modelo local) para sugerir revisão, continuação
  e ajustes de texto no editor, sempre com o autor aprovando o que entra no
  documento. Por enquanto o foco é resumo e perguntas sobre documentos; sem
  data prometida.

## Branches

- `main`: base multiplataforma, app completo e documentação do projeto;
- `Lite`: a variante enxuta descrita acima, ramificada de `main` a cada release.

As antigas branches de entrega `app` e `web` foram aposentadas na v2.2.0 — o
workflow de release (`release.yml`) já compila APKs, o pacote web e o servidor
a cada tag. Os últimos estados delas ficam nas tags `archive/app` e
`archive/web`.

## Novidades da 2.5

- gesto de voltar retorna à pasta mãe e cancela seleções ou buscas antes de sair;
- biblioteca com layouts padrão, grade compacta e lista compacta; os compactos não mostram prévia;
- seleção de leitura mantém os blocos selecionados durante a rolagem e oferece copiar o documento inteiro;
- temas em uma lista, com filtro claro/escuro, novas paletas e uma combinação personalizada salva;
- Charis e Alegreya offline, além de [importação de fontes locais](docs/FONTES.md);
- opção para manter a tela ligada durante a leitura;
- [CLI opcional](docs/CLI.md) para gerenciar a biblioteca do servidor, diretamente ou por SSH;
- token opcional de acesso ao servidor e timestamps de sincronização com fuso explícito.

## Rodando localmente

Requer Flutter 3.47 ou mais recente.

```bash
flutter pub get
flutter run
```

Para escolher um destino:

```bash
flutter run -d chrome
flutter run -d android
```

## Builds

```bash
bash tool/build_web.sh
flutter build apk --release --split-per-abi   # um APK por arquitetura
flutter build apk --release                   # universal, todas juntas
```

Para a variante enxuta, faça o mesmo a partir da branch `Lite`
(`git switch Lite`). O CI de release já compila as duas a cada tag.

O script web inclui o runtime Flutter, as quinze famílias de leitura (as que não são o padrão, carregadas sob demanda), os fallbacks Noto para emojis e símbolos, e roda tudo a partir do próprio `build/web`; a aplicação não depende de Google Fonts nem de um CDN em execução. A branch `Lite` empacota as mesmas fontes.

As vozes neurais rodam via `sherpa_onnx`, que traz bibliotecas nativas para cada arquitetura Android. Por isso o `--split-per-abi`: um APK `arm64-v8a` carrega só a biblioteca do próprio aparelho, enquanto o universal carrega as de todas. Os modelos de voz **não** vão no APK — são baixados sob demanda pelo app, de dentro das configurações. A branch `Lite` não inclui `sherpa_onnx`.

Os arquivos ficam armazenados localmente no dispositivo/navegador com `shared_preferences`. O Sépia não envia conteúdo para servidores.

## Web e self-hosting

Na web, a biblioteca é salva no armazenamento local do navegador e fica vinculada à origem usada para acessar o Sépia — por exemplo, `https://sepia-md.netlify.app`. O servidor entrega apenas os arquivos estáticos do app; os documentos não são enviados para ele. Visitantes diferentes não compartilham bibliotecas, e o Netlify não recebe o conteúdo dos documentos. Alguém usando o mesmo perfil do navegador e a mesma origem, porém, terá acesso àquela biblioteca local.

Por isso, self-hosting é o foco recomendado para uma instalação privada e com endereço estável. Ainda assim, o usuário deve exportar documentos importantes: limpar os dados do site, trocar de navegador ou mudar o domínio pode tornar a biblioteca local inacessível.

O pacote web self-hostable e o servidor de sincronização `sepia-*-server.py`
são anexados a cada GitHub Release.

### Servidor de sincronização

`sepia-<versão>-server.py` é um único arquivo Python (só a biblioteca padrão,
3.9+). Ele expõe uma API JSON pequena e atômica em `/api/documents`,
`/api/folders`, `/api/settings`, `/api/bookmarks`, `/api/summaries` e
`/api/ai-chats` — é isso que os apps Android
(Sépia **e** Sépia Lite) e a web usam para manter a biblioteca igual em vários
aparelhos. Nenhum conteúdo passa por terceiros: os dados ficam em arquivos JSON
ao lado do script. Ele **não** é o app Flutter — pra hospedar o sync você nunca
precisa "baixar o app inteiro".

Dá pra rodar de dois jeitos:

- **Só sync (headless).** É o modo recomendado para uma instância que só é
  acessada pelos apps nativos. Não precisa da pasta `web/` — qualquer rota que
  não seja `/api/...` ou `/healthz` responde 404, e é só isso.
- **Sync + interface web.** Extraia `sepia-<versão>-web.tar.gz` numa pasta
  `web/` ao lado do script; aí o servidor também entrega o app web na raiz.

**Passo a passo:**

1. **Coloque os arquivos juntos** num diretório no servidor (um mini-PC, um
   VPS, um celular velho com Termux):

   ```
   sepia-server/
   ├── main.py            # renomeado de sepia-<versão>-server.py
   ├── restart-sepia.sh   # opcional, reinício "à prova de porta ocupada"
   ├── web/               # SÓ no modo com interface: conteúdo de sepia-<versão>-web.tar.gz
   └── data/              # criado sozinho; guarda os .json da biblioteca
   ```

2. **Suba o servidor.** Por padrão ele escuta em `0.0.0.0:8888`:

   ```bash
   python3 main.py
   # ou personalizando:
   SEPIA_PORT=9000 SEPIA_DATA_DIR=/var/lib/sepia python3 main.py
   ```

   Variáveis: `SEPIA_PORT` (padrão `8888`), `SEPIA_WEB_DIR` (padrão `./web`),
   `SEPIA_DATA_DIR` (padrão `./data`). Para deixar rodando, use `systemd`,
   `pm2`, um `tmux`, ou o `restart-sepia.sh` incluído (feito para Termux, mas
   adaptável — ele derruba a instância antiga, espera a porta liberar e
   confirma com `curl .../healthz`). O `/healthz` funciona nos dois modos e
   devolve `{"ok": true, ...}` — bom para _healthcheck_ de systemd/Docker.

   Exemplo de unidade systemd (modo só-sync):

   ```ini
   [Unit]
   Description=Sepia sync
   After=network.target

   [Service]
   Environment=SEPIA_PORT=8888
   Environment=SEPIA_DATA_DIR=/var/lib/sepia
   Environment=SEPIA_WEB_DIR=/var/lib/sepia/web-none
   ExecStart=/usr/bin/python3 /opt/sepia/main.py
   Restart=on-failure

   [Install]
   WantedBy=multi-user.target
   ```

3. **Exponha o endereço.** Numa LAN, `http://IP-DO-SERVIDOR:8888` já basta.
   Para acesso externo, ponha atrás de um proxy reverso com HTTPS
   (Caddy, nginx, Cloudflare Tunnel) — o servidor não termina TLS sozinho.

4. **Ligue a sincronização no app.** Em **Configurações → Sincronização**,
   ative *Sincronizar com servidor* e informe o endereço base
   (`https://sepia.seudominio.com` ou `http://192.168.0.10:8888`). Deixe o
   campo vazio **apenas** na web servida pelo próprio servidor — aí ele usa a
   própria origem. Use *Testar conexão* para confirmar, e puxe a biblioteca
   para baixo para forçar uma sincronização.

Desligar a sincronização pergunta se você quer apagar também a cópia que está
no servidor; a biblioteca local nunca é afetada por essa escolha.

**Atualização remota do servidor.** A partir da versão que traz o
atualizador, o servidor se atualiza pelo aplicativo, sem SSH: em
**Configurações → Sincronização**, o app mostra a versão do servidor
conectado e, havendo release mais nova, o botão **Atualizar servidor**.
Ao confirmar, o próprio servidor baixa o `sepia-<versão>-server.py` (e o
pacote web, se ele serve a interface) da release oficial no GitHub,
confere o SHA-256 contra o `SHA256SUMS.txt`, guarda backup da versão
atual ao lado do script (`main.py.bak-<versão>`), troca os arquivos e se
reinicia com os mesmos argumentos e variáveis de ambiente. Se a versão
nova não responder saudável, um processo de guarda rodando a cópia antiga
restaura o backup e sobe a versão anterior sozinho. Os dados da
biblioteca nunca são tocados.

Regras de segurança dessa atualização: **sempre** com o `SEPIA_TOKEN`
válido, inclusive vindo de localhost — atrás de um proxy reverso local,
todo pedido remoto chega como loopback, então acesso local não prova
nada. **Sem token configurado no servidor, a atualização remota fica
desligada** e o aplicativo bloqueia o botão explicando o porquê; defina
`SEPIA_TOKEN` para poder atualizar pelo app. O aplicativo só informa a versão desejada, nunca
uma URL ou código: os endereços de download são montados pelo servidor,
sempre no repositório oficial, e downgrade é recusado. Servidores
anteriores ao atualizador não têm esse endpoint: eles precisam de **uma
última atualização manual** (trocar o script como antes) para passar a se
atualizar pelo aplicativo — o app avisa quando esse é o caso. Limites:
o diretório do script precisa ser gravável pelo usuário do servidor;
arquivos auxiliares do pacote TTS (`server_tts.py` e companhia) e a CLI
não entram na atualização remota; em Windows o reinício/rollback é
melhor-esforço (o desenho é pensado para Linux/Termux/systemd).

### Publicar no Netlify

1. Execute `bash tool/build_web.sh` ou baixe e extraia o arquivo `sepia-*-web.tar.gz` da Release.
2. No painel do Netlify, abra **Deploys** e arraste a pasta `build/web` inteira para a área de deploy manual.
3. Em **Domain management**, defina o endereço desejado, como `sepia-md.netlify.app`.

Os arquivos `_headers` e `_redirects` já são incluídos na build para compatibilidade com WebAssembly, rotas estáticas e uma política que mantém scripts e fontes na própria origem, permite conexões HTTP(S) aos servidores escolhidos e reprodução de áudio em memória.

## Releases

Tags semânticas publicam automaticamente um GitHub Release com, para **Sépia** e **Sépia Lite**, um APK por arquitetura e um universal, além do pacote web estático, o `main.py` do servidor e checksums SHA-256:

```bash
git tag v1.2.0
git push origin v1.2.0
```

O workflow constrói a branch `Lite` a partir do mesmo commit da tag (num
_worktree_ separado), então mantenha `Lite` atualizada antes de taguear.

As notas de cada Release são geradas dos commits; o [`CHANGELOG.md`](CHANGELOG.md)
resume as mudanças por versão e traz uma seção **Não lançado** para o que já
está em `main` sem tag.

**Baixe o `arm64-v8a`** — é a arquitetura de praticamente todo celular Android atual, e é o menor dos APKs. O `armeabi-v7a` serve aparelhos antigos, o `x86_64` serve emuladores, e o universal existe só como recurso de compatibilidade, sendo bem maior porque carrega as bibliotecas nativas de todas as arquiteturas ao mesmo tempo.

Todos usam a assinatura de desenvolvimento atual e são indicados para instalação direta/testes. Para builds de release permanentes, configure os secrets `KEYSTORE_BASE64`, `KEY_ALIAS`, `KEY_STORE_PASSWORD` e `KEY_PASSWORD` no repositório GitHub — o workflow restaura a keystore automaticamente. Antes de distribuir pela Play Store, prefira um Android App Bundle — o próprio Play entrega só a ABI de cada aparelho.

## Stack

Flutter + Material 3, `flutter_markdown_plus`, `highlight`, `file_picker` (importar e exportar), `shared_preferences`, `sherpa_onnx` (voz neural on-device) e fontes OFL empacotadas localmente — a branch `Lite` só não inclui `sherpa_onnx`.

## Licença

MIT.

## Contribuindo

Critérios de revisão, comandos obrigatórios e padrões de janelas estão em
[CONTRIBUTING.md](CONTRIBUTING.md). Para relatar problemas de segurança, veja
[SECURITY.md](SECURITY.md).

[Modelos e licenças Supertonic](docs/SUPERTONIC.md).
