## Sépia 2.10.0

A 2.10 traz a atualização remota do servidor: nunca mais SSH só para atualizar.

- Nas configurações de sincronização, o aplicativo mostra a versão do servidor conectado e, havendo versão mais nova, oferece o botão **Atualizar servidor**. O servidor baixa a release oficial do GitHub, confere o SHA-256, guarda backup da versão atual, troca o script (e o pacote web, se servido junto), reinicia sozinho e volta para a versão anterior se a nova não responder saudável. Os dados da biblioteca não são tocados.
- Por segurança, a atualização exige o `SEPIA_TOKEN` configurado no servidor e informado no aplicativo. Sem token, ela fica desligada — atrás de um proxy reverso, "acesso local" não prova nada. Servidores anteriores a esta versão precisam de uma última atualização manual para ganhar o atualizador; depois disso, é só o botão no aplicativo.
- No modo leitura, criar marcador e ver marcadores ficam sempre visíveis na barra, mesmo em tela compacta, e a barra não some mais enquanto uma folha está aberta sobre o leitor.
- O consentimento de envio ao Gemini foi reescrito para cobrir o chat da 2.9 e precisa ser aceito de novo.
- Correções de uma re-revisão completa desde a 2.8: excluir documento cancela a geração em andamento, o chat não responde de resumo desatualizado, mensagens apagadas não voltam pelo merge entre aparelhos e o modelo local nunca carrega duas vezes ao mesmo tempo.

A atualização inclui Sépia e Sépia Lite para Android, além dos pacotes web, Linux e servidor. O arquivo `SHA256SUMS.txt` permite conferir a integridade dos downloads.
