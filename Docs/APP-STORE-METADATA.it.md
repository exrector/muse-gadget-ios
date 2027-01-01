# Pal Again — App Store (Italiano)

## Testo promozionale (Promotional text)

Dai nuova vita a un vecchio iPhone, iPad o iPod touch come gadget per Muse AI: chiamate, Hey Muse, Salute, Casa, chat e avatar. Senza abbonamenti né pubblicità.

## Sottotitolo (Subtitle)

`SDK client Muse AI`

## Parole chiave (Keywords)

`gadget,assistente,compagno,vecchio,riuso,voce,chat,avatar,widget,fotocamera,casasmart`

## Descrizione

Pal Again dà a un iPhone, iPad o iPod touch meno recente un nuovo lavoro: diventare un gadget per il tuo Muse con schermo, microfono, altoparlante, fotocamera e sensori.

COS’È QUESTA APP

Il Muse Gadget SDK open source definisce il protocollo dei gadget ESP32 e Linux. Pal Again lo implementa in modo indipendente per iOS e iPadOS, con lo stesso abbinamento, connessione e comandi. Senza saldature né terminale.

Pal Again è un client. Il tuo assistente, il tuo account e le tue conversazioni restano su Muse. L’app offre all’assistente uno spazio sul dispositivo per vedere, ascoltare e parlare.

COSA SA FARE

• Un avatar con il volto e il nome del tuo assistente, che si anima quando ascolta, pensa e parla
• Chiamate vocali e video dal vivo con Muse (beta), full-duplex e con trascrizione in tempo reale nella chat
• Parola di attivazione locale «Hey Muse» sulla schermata principale, elaborata interamente sul dispositivo
• Chat testuale, foto, PDF e note vocali
• Sintesi vocale dall’altoparlante del dispositivo
• Schede, didascalie e widget in tutte le dimensioni supportate
• Apple Salute (lettura e scrittura), Apple Casa (iOS/iPadOS 16.2+), Calendario, Promemoria e timer intelligenti
• Comandi per Muse: fotocamera, posizione, sensori di movimento, vibrazione, torcia, luminosità dello schermo e stato del dispositivo
• Comandi Rapidi di Apple e dispositivi in rete locale, ciascuno autorizzato con un tocco
• Un elenco esplicito di comandi: iOS non ha una shell, quindi Muse non può eseguire codice arbitrario né leggere file arbitrari
• Controllo DockKit opzionale con un supporto motorizzato compatibile. Sugli iPhone compatibili, Muse può misurare su richiesta la distanza da una superficie davanti al dispositivo tramite TrueDepth.

Le chiamate vocali e video richiedono un account Muse con le chiamate abilitate. Se l’app Muse non mostra il pulsante di chiamata, non funzioneranno neppure qui. Le altre funzioni restano disponibili.

COSA TI SERVE

• Un altro telefono con l’app Muse e la Modalità sviluppatore attiva. Un telefono con Muse non può fare da gadget a se stesso
• Il tuo SDK Token da gadgets.muse.ai. Pal Again non ne include uno
• Mantieni l’app visibile per le normali funzioni del gadget. iOS può sospendere la connessione in background; al ritorno si riconnette. Ideale con supporto e caricabatterie.

Verificata su iPhone 6s (iOS 15.8.8) e iPad di 6ª generazione (iPadOS 17.7.11), i dispositivi più datati che abbiamo per i test. Installabile su iPhone, iPad e iPod touch con iOS/iPadOS 15 o successivo. Disponibile in 11 lingue.

I TUOI DATI

Pal Again non richiede registrazione, non include SDK pubblicitari né tracciamento tra app. Come un gadget fisico SDK, comunica direttamente con il tuo Muse e invia i dati delle funzioni solo quando le usi tu o Muse. iOS chiede prima il permesso e ogni funzione resta disattivata finché non la abiliti. Il tuo token è custodito nel Portachiavi iOS.

Dopo l’abbinamento, l’app chiede una sola volta se inviare statistiche di test anonime e report Apple MetricKit di crash e blocchi. Non includono mai testi della chat, trascrizioni, token, nomi, file, foto o audio e si possono disattivare nelle Impostazioni.

PERCHÉ È A PAGAMENTO

Acquisto una tantum, senza abbonamenti, pubblicità o acquisti in-app. Il codice sorgente è disponibile secondo le licenze del repository (materiale originale di Pal Again: Pal Again Noncommercial and No AI License 1.0; componenti upstream e di terzi mantengono le rispettive licenze). Puoi compilarlo e firmarlo nel rispetto di tali condizioni. Il prezzo copre la versione pronta all’installazione, l’Apple Developer Program, le build firmate, i test su hardware meno recente e lo sviluppo continuo.

CODICE SORGENTE E SUPPORTO

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

Hai trovato un bug? Usa «Invia un rapporto» nelle Impostazioni oppure scrivi a support@exrector.com.

Pal Again è un progetto indipendente della community. Muse e i relativi marchi appartengono ai rispettivi proprietari.

## Novità (2.2 / App Store)

• Sei nuove lingue dell’interfaccia: cinese tradizionale, coreano, tedesco, francese, portoghese brasiliano e italiano. Ora sono 11.
• Miglioramenti all’interfaccia delle chiamate e alle indicazioni di stato durante le conversazioni.
• Layout Classic e Modern, con sottotitoli opzionali delle chiamate forniti dal server nella vista a tutto schermo.
