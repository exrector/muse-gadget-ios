# Pal Again — App Store (Português — Brasil)

## Texto promocional (Promotional text)

Dê uma nova vida a um iPhone, iPad ou iPod touch antigo como gadget do Muse AI: chamadas, Hey Muse, Saúde, Casa, chat e avatar. Sem anúncios ou assinaturas.

## Subtítulo (Subtitle)

`SDK client Muse AI`

## Palavras-chave (Keywords)

`gadget,assistente,companheiro,antigo,aparelho,reutilizar,voz,chat,avatar,widget,casa inteligente`

## Descrição

Pal Again dá a um iPhone, iPad ou iPod touch antigo uma nova função: servir de gadget para o seu Muse, com tela, microfone, alto-falante, câmera e sensores.

O QUE É ESTE APP

O Muse funciona com gadgets físicos, e o Muse Gadget SDK de código aberto define como eles se conectam. O SDK inclui clientes para ESP32 e Linux. O Pal Again é uma implementação independente do mesmo protocolo para iOS e iPadOS: emparelha do mesmo jeito, conecta do mesmo jeito e responde aos mesmos comandos. O gadget é um aparelho que você já tem — sem solda e sem terminal.

O Pal Again é um cliente. Seu assistente, sua conta e suas conversas ficam no Muse. O app dá ao assistente um lugar no seu dispositivo para ver, ouvir e falar.

O QUE ELE FAZ

• Um avatar com o rosto e o nome do seu assistente, que se move ao ouvir, pensar e falar
• Chamadas de voz e vídeo ao vivo com o Muse (beta), full-duplex e com transcrição em tempo real no chat
• Palavra de ativação local “Hey Muse” na tela principal — processada totalmente no dispositivo
• Chat de texto, fotos, PDFs e mensagens de voz
• Fala pelo alto-falante do dispositivo
• Cartões, legendas e widgets em todos os tamanhos suportados
• Apple Saúde (leitura e gravação), Apple Casa (iOS/iPadOS 16.2+), Calendário, Lembretes e timers inteligentes
• Comandos para o Muse: câmera, localização, sensores de movimento, vibração, lanterna, brilho da tela e status do dispositivo
• Atalhos da Apple e dispositivos na rede local, sempre autorizados com um toque
• Lista explícita de comandos: o iOS não tem shell, então o Muse não executa código arbitrário nem lê arquivos arbitrários
• Controle DockKit opcional com suporte motorizado compatível. Em iPhones compatíveis, o Muse pode medir, quando solicitado, a distância até uma superfície à frente usando TrueDepth.

Chamadas de voz e vídeo exigem uma conta Muse com chamadas habilitadas. Se o app Muse não mostrar o botão de chamada, as chamadas também não funcionarão aqui. As demais funções continuam disponíveis.

DO QUE VOCÊ PRECISA

• Outro celular com o app Muse e Modo Desenvolvedor ativado. O celular que roda o Muse não pode ser seu próprio gadget
• Seu próprio SDK Token em gadgets.muse.ai. O Pal Again não inclui um token
• Mantenha o app visível para as funções normais do gadget. O iOS pode suspender a conexão em segundo plano; ela volta ao reabrir o app. Ideal com suporte e carregador.

Testado no iPhone 6s (iOS 15.8.8) e no iPad de 6ª geração (iPadOS 17.7.11), nossos aparelhos mais antigos. Instalável em iPhone, iPad e iPod touch com iOS/iPadOS 15 ou posterior. Disponível em 11 idiomas.

SEUS DADOS

O Pal Again não tem cadastro, SDK de anúncios nem rastreamento entre apps. Como um gadget físico do SDK, ele fala diretamente com o seu Muse e só envia dados quando você ou o Muse usam uma função. O iOS pede permissão antes e cada recurso fica desligado até você autorizar. Seu token fica protegido no Chaveiro do iOS.

Após o emparelhamento, o app pergunta uma vez se pode enviar estatísticas anônimas de teste e relatórios de falha/travamento do Apple MetricKit. Eles nunca incluem texto do chat, transcrições, tokens, nomes, arquivos, fotos ou áudio, e podem ser desligados nos Ajustes.

POR QUE O APP É PAGO

Compra única, sem assinatura, sem anúncios e sem compras internas. O código-fonte está disponível publicamente conforme as licenças do repositório (material original do Pal Again: Pal Again Noncommercial and No AI License 1.0; componentes upstream e de terceiros mantêm suas licenças). É possível compilar e assinar seguindo essas condições. O preço é pela versão pronta para instalar e cobre a assinatura do Apple Developer Program, builds assinados, testes em aparelhos antigos e melhorias contínuas.

CÓDIGO ABERTO E SUPORTE

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

Encontrou um erro? Use “Enviar relatório” nos Ajustes ou escreva para support@exrector.com.

Pal Again é um projeto independente da comunidade. Muse e marcas relacionadas pertencem aos seus respectivos proprietários.

## Novidades (2.2 / App Store)

• Seis novos idiomas de interface: chinês tradicional, coreano, alemão, francês, português do Brasil e italiano. Agora são 11 idiomas.
• Melhorias na interface de chamadas e nas indicações de estado durante as conversas.
• Interfaces Classic e Modern, com legendas opcionais de chamadas fornecidas pelo servidor em tela cheia.
