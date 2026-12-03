# TTS remoto

Disponível no Sépia e no Sépia Lite a partir da versão 2.5.7. O cliente usa HTTP,
reprodução de áudio e armazenamento seguro, sem modelos de IA adicionais na Lite.
A voz do sistema e as opções locais continuam disponíveis.

## No aplicativo

Abra **Configurações → Leitura em voz alta → Voz por API ou servidor → Configurar
TTS remoto**. Selecione o destino e informe seus dados. A autorização de envio é
local a este aparelho. A lista é atualizada ao abrir uma configuração conectada. Use “Atualizar lista
de vozes” depois de adicionar uma voz ao provedor. A opção “Digitar o
identificador da voz” fica dentro do seletor. A prévia gera áudio e pode
consumir cota.

- **Azure Speech:** chave de um recurso Speech, região correspondente (por
  exemplo, `brazilsouth`), voz e idioma. Um exemplo de voz brasileira é
  `pt-BR-AntonioNeural`, com idioma `pt-BR`.
- **ElevenLabs:** chave da conta, escolha de voz e modelo. O valor inicial é
  `eleven_multilingual_v2`. O seletor carrega todas as páginas da lista de vozes
  acessíveis à conta. A chave precisa ter acesso de leitura a vozes e permissão
  de síntese para reproduzir áudio.
  O Multilingual v2 detecta o idioma automaticamente; os modelos v2.5 e v3
  recebem `language_code`; os demais não recebem o campo.
  O sotaque depende também da voz escolhida.
- **Servidor Sépia:** endereço e token do servidor que executará a síntese.
  Endereço vazio usa o servidor da sincronização ou, no navegador, a origem
  da página. O token da sincronização só é herdado quando o endereço também é
  herdado. Um endereço próprio exige seu próprio token; credenciais da
  biblioteca não são encaminhadas automaticamente a outro servidor.

**O texto sai do aparelho neste modo.** O Sépia envia somente os trechos de fala
preparados pelo leitor e as consultas de vozes necessárias. As políticas de
tratamento e retenção dos provedores se aplicam. Não há promessa de retenção zero.

Configuração e chave ficam no armazenamento seguro nativo, separadas das
preferências sincronizadas, exportações da biblioteca e backups Android da
biblioteca. No navegador, duram somente na sessão atual. É possível apagá-las
pela própria configuração. No iOS, a chave usa Keychain restrito ao aparelho. A seleção do motor pode sincronizar; as credenciais e
a autorização de envio não sincronizam.

“Preparar a próxima fala” começa desligado: mesmo um áudio antecipado que seja
cancelado pode consumir cota no provedor. Quando ligado, reutiliza o buffer de
até três áudios e evita solicitar duas vezes um mesmo trecho já preparado.
Pausar, pular e alterar velocidade invalidam respostas antigas. Cancelar a
requisição não garante que o provedor interrompa a geração ou deixe de cobrar.
Não há repetição automática de chamadas que falhem.

## Gratuidade e cobrança

Consulta em **21/10/2026**; verifique as condições atuais na conta do provedor:

- [Azure Speech](https://azure.microsoft.com/en-us/pricing/details/speech/): o
  nível **Free F0** informa 500 mil caracteres neurais por mês. O recurso
  precisa estar nesse nível; não se deve presumir que uma chave de um recurso
  pago receba a mesma franquia. Há limite de solicitações no F0.
- [ElevenLabs](https://elevenlabs.io/pricing/api): a oferta gratuita informa
  10 mil créditos mensais; conversão por modelo, vozes acessíveis e permissões
  de uso dependem do plano. Consulte também os termos da conta.

O aplicativo não cria uma conta nem contrata um plano e não controla o saldo
remoto. O serviço pode cobrar conforme a configuração de cobrança do usuário.
Erros de autenticação, cota, indisponibilidade e servidor ocupado são exibidos
sem incluir texto privado ou a chave na mensagem.

## Síntese no próprio servidor

O servidor básico usa a biblioteca padrão do Python. Para disponibilizar a
síntese, instale o pacote `sepia-<versão>-tts-server.tar.gz` da release no
mesmo diretório do servidor, preservando os dados e as variáveis existentes.
O pacote inclui o código e os manifestos. Os pesos só são baixados mediante
uma solicitação de instalação.

No aplicativo, selecione **Servidor Sépia → Modelos de voz no servidor**.
Com o token do servidor, escolha **Baixar** e aguarde a instalação. Toque em
**Usar modelo** e escolha uma voz no seletor. O **tiny-voca PT-BR** tem as
vozes F e M e cerca de 21,4 MB. O **Supertonic 3 FP32** tem as vozes M1 e M2
e cerca de 381 MiB. O servidor carrega os pesos na primeira fala.

No Termux, a instalação sob demanda usa os pacotes `python-numpy`,
`python-onnxruntime` e `espeak` que estiverem faltando. Em Linux, o servidor
usa NumPy e ONNX Runtime existentes ou cria um ambiente virtual privado em
`data/tts/runtime` se houver wheels compatíveis. Para escolher tiny-voca em
Linux, instale também o pacote `espeak-ng` pelo sistema. A sincronização pode
continuar durante o download. O log da instalação fica em `data/tts/install.log`.
Quem usa apenas a sincronização pode manter o pacote básico e não precisa
instalar o runtime de voz. O servidor entrega o WAV pronto ao aplicativo.

### Instalação manual

Em Linux com Python 3.11 ou mais recente e wheels compatíveis:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements-tts.txt
.venv/bin/python server_tts.py --install "$HOME/.local/share/sepia/tts-supertonic-3"
export SEPIA_TTS_MODEL_DIR="$HOME/.local/share/sepia/tts-supertonic-3"
export SEPIA_TTS_ENABLED=1
# Configure SEPIA_TOKEN com seu token privado antes de expor a síntese à rede.
.venv/bin/python main.py
```

No Termux, quando os pacotes estiverem disponíveis no repositório configurado:

```sh
pkg install python-onnxruntime python-numpy
python3 server_tts.py --install "$HOME/.local/share/sepia/tts-supertonic-3"
export SEPIA_TTS_MODEL_DIR="$HOME/.local/share/sepia/tts-supertonic-3"
export SEPIA_TTS_ENABLED=1
python3 main.py
```

### tiny-voca para português brasileiro

O pacote do servidor 2.6.3 oferece duas vozes, `F` e `M`, com cerca de 21,4 MB
de pesos. A síntese roda na CPU do seu servidor e fica disponível na lista de
vozes do Sépia e do Sépia Lite. Instale também o executável `espeak-ng` no
servidor. O modelo foi treinado com a versão 1.51 do eSpeak NG.

No mesmo ambiente Python acima, instale e selecione o modelo:

```sh
.venv/bin/python server_tts.py --model tiny-voca --install "$HOME/.local/share/sepia/tts-tiny-voca"
export SEPIA_TTS_MODEL=tiny-voca
export SEPIA_TTS_MODEL_DIR="$HOME/.local/share/sepia/tts-tiny-voca"
export SEPIA_TTS_ENABLED=1
.venv/bin/python main.py
```

O servidor anuncia as vozes do modelo ativo. Após a troca, consulte a lista
de vozes novamente no aplicativo e selecione `F` ou `M` e o idioma português
brasileiro. A licença Apache 2.0 e o aviso de atribuição acompanham o modelo e
o código do fonetizador. [Projeto tiny-voca PT-BR](https://github.com/Haple/tiny-voca-ptbr-kokoro/tree/1e7ed993260ecdd91552762f7403c00632bf5dab)

### Uso do servidor com os dois modelos

Em páginas HTTPS, o navegador exige um destino HTTPS para servidores remotos;
CORS e a política da hospedagem também precisam permitir o destino. O pacote web
permite conexões HTTP(S) e áudio em memória; scripts e fontes continuam locais.

Os pesos são obtidos de uma revisão fixa, verificados por tamanho e SHA-256. A
licença Open RAIL-M acompanha os pesos do Supertonic; veja [SUPERTONIC.md](SUPERTONIC.md).
O helper Python upstream conserva sua licença MIT em `vendor/`.

Configurações manuais existentes são reconhecidas pelo catálogo quando os
arquivos do modelo estão presentes. Um modelo selecionado no aplicativo tem
precedência sobre o modelo indicado pelas variáveis. A ativação fica no
servidor, separada dos arquivos da biblioteca.

Endpoints autenticados:

- `GET /api/tts/voices`: informa disponibilidade, idiomas e vozes. Não carrega
  os modelos nem gera áudio.
- `POST /api/tts/speech`: JSON com `text`, `voice` (um ID anunciado pelo servidor), `language` (`pt`,
  por exemplo) e `speed` (0,5–2); devolve WAV. Máximo de 1.200 caracteres.
- `GET /api/tts/manage`: retorna o catálogo, o modelo ativo e o estado da instalação.
- `PUT /api/tts/manage`: inicia `install`, `activate`, `disable` ou `remove`.
  Informe o `model` nas operações sobre um modelo.
- `PUT /api/server-config`: aceita `{"ttsEnabled": true}` ou `false`, com as
  mesmas regras de administração usadas para a CLI.

Uma síntese ocupa o backend; outra recebe HTTP 429, sem fila ilimitada. A síntese
não mantém o lock da biblioteca. Áudio e texto são processados em memória e não
são gravados pelo backend. O endpoint de síntese exige `SEPIA_TOKEN` para clientes
fora do loopback. Use HTTPS ou um túnel em redes não confiáveis.

## Validação

Contratos Azure/ElevenLabs são conferidos com documentação oficial e respostas
simuladas; é preciso uma chave própria para verificar acesso e qualidade reais
na respectiva conta. O backend Sépia é validado com geração real e cliente
Flutter, incluindo autenticação, limites, cancelamento e navegação. Essas
verificações não são um benchmark de celular nem de todos os provedores.

Referências: [REST Azure](https://learn.microsoft.com/en-us/azure/ai-services/speech-service/rest-text-to-speech),
[vozes ElevenLabs](https://elevenlabs.io/docs/api-reference/voices/search),
[síntese ElevenLabs](https://elevenlabs.io/docs/api-reference/text-to-speech/convert),
[limites Azure](https://learn.microsoft.com/en-us/azure/ai-services/speech-service/speech-services-quotas-and-limits).
