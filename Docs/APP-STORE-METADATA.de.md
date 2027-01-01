# Pal Again — App Store (Deutsch)

## Werbetext (Promotional text)

Verwandle ein älteres iPhone, iPad oder einen iPod touch in ein Gadget für dein Muse AI: Anrufe, Hey Muse, Apple Health, Apple Home, Chat & Avatar. Ohne Abo oder Werbung.

## Untertitel (Subtitle)

`SDK client Muse AI`

## Schlüsselwörter (Keywords)

`gadget,assistent,begleiter,altgerät,wiederverwendung,stimme,chat,avatar,widget,smarthome`

## Beschreibung

Pal Again gibt einem älteren iPhone, iPad oder iPod touch eine neue Aufgabe: ein Gadget für dein Muse mit Bildschirm, Mikrofon, Lautsprecher, Kamera und Sensoren.

WAS DIESE APP IST

Das Open-Source-Muse-Gadget-SDK definiert das Protokoll für ESP32- und Linux-Gadgets. Pal Again implementiert es unabhängig für iOS und iPadOS, mit derselben Kopplung, Verbindung und denselben Befehlen. Ohne Löten oder Terminal.

Pal Again ist ein Client. Dein Assistent, dein Konto und deine Unterhaltungen bleiben bei Muse. Die App gibt deinem Assistenten einen Platz auf deinem Gerät, um zu sehen, zu hören und zu sprechen.

WAS SIE KANN

• Ein Avatar mit dem Gesicht und Namen deines Assistenten, der sich beim Zuhören, Denken und Sprechen bewegt
• Live-Sprach- und Videoanrufe mit Muse (Beta), inklusive Gegensprechen und Live-Transkript im Chat
• Lokales Aktivierungswort „Hey Muse“ auf dem Hauptbildschirm — vollständig auf dem Gerät verarbeitet
• Textchat, Fotos, PDFs und Sprachnachrichten
• Sprachausgabe über den Gerätelautsprecher
• Karten, Untertitel und Widgets in allen Größen, die dein Gerät unterstützt
• Apple Health (Lesen & Schreiben), Apple Home (iOS/iPadOS 16.2+), Kalender, Erinnerungen und smarte Timer
• Befehle für Muse: Kamera, Standort, Bewegungssensoren, Haptik, Taschenlampe, Bildschirmhelligkeit und Gerätestatus
• Apple-Kurzbefehle und Geräte im lokalen Netzwerk — jede Aktion wird per Tipp bestätigt
• Eine explizite Befehlsliste. iOS hat keine Shell, sodass Muse weder beliebigen Code ausführen noch beliebige Dateien lesen kann
• Optionale DockKit-Steuerung mit kompatiblem motorisierten Stativ. Auf unterstützten iPhones kann Muse auf Anfrage die Entfernung zur Oberfläche direkt vor dem Gerät mit der TrueDepth-Kamera messen.

Sprach- und Videoanrufe erfordern ein Muse-Konto mit aktivierter Anruffunktion. Fehlt die Anruftaste in der Muse-App, sind auch hier keine Anrufe möglich. Andere Funktionen bleiben verfügbar.

WAS DU BRAUCHST

• Ein zweites Telefon mit der Muse-App und aktiviertem Entwicklermodus. Ein Telefon mit Muse kann nicht sein eigenes Gadget sein
• Deinen eigenen SDK Token von gadgets.muse.ai. Pal Again enthält keinen vorinstallierten Token
• Die App für normale Gadget-Funktionen im Vordergrund lassen. iOS kann die Verbindung im Hintergrund unterbrechen; beim Zurückkehren wird sie wiederhergestellt. Ideal mit Ständer und Ladegerät.

Bestätigt auf iPhone 6s (iOS 15.8.8) und iPad 6. Generation (iPadOS 17.7.11) — den ältesten Geräten, die wir zum Testen haben. Installierbar auf iPhone, iPad und iPod touch ab iOS/iPadOS 15. Verfügbar in 11 Sprachen.

DEINE DATEN

Pal Again hat keine Registrierung, kein Werbe-SDK und kein App-übergreifendes Tracking. Wie ein physisches SDK-Gadget kommuniziert die App direkt mit deinem Muse, und Funktionsdaten werden nur übertragen, wenn du oder Muse eine Funktion nutzt. iOS fragt vorher nach deiner Erlaubnis; jede Funktion bleibt aus, bis du sie freigibst. Dein Token liegt sicher im iOS-Schlüsselbund.

Nach dem Koppeln fragt die App einmalig, ob anonyme Teststatistiken sowie Apple-MetricKit-Absturz- und Hängerberichte gesendet werden dürfen. Sie enthalten niemals Chattexte, Transkripte, Tokens, Namen, Dateien, Fotos oder Audio und lassen sich in den Einstellungen deaktivieren.

WARUM DIE APP ETWAS KOSTET

Einmalkauf ohne Abo, Werbung oder In-App-Käufe. Der Quellcode ist gemäß den Lizenzbedingungen im Repository öffentlich verfügbar (eigene Pal-Again-Inhalte: Pal Again Noncommercial and No AI License 1.0; Upstream- und Drittanbieter-Code behält seine Lizenz). Ein eigener Build ist gemäß diesen Bedingungen möglich. Der Preis gilt für die sofort installierbare App-Store-Version und deckt Apple Developer Program, signierte Builds, Tests auf älterer Hardware sowie laufende Verbesserungen.

QUELLCODE UND SUPPORT

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

Fehler gefunden? Nutze „Bericht senden“ in den Einstellungen oder schreibe an support@exrector.com.

Pal Again ist ein unabhängiges Community-Projekt. Muse und zugehörige Marken gehören ihren jeweiligen Eigentümern.

## Neuigkeiten (2.2 / App Store)

• Sechs neue Oberflächensprachen: traditionelles Chinesisch, Koreanisch, Deutsch, Französisch, brasilianisches Portugiesisch und Italienisch. Jetzt 11 Sprachen.
• Verbesserte Anrufoberfläche und Statusanzeigen während des Gesprächs.
• Classic- und Modern-Layouts mit optionalen serverseitigen Anrufuntertiteln in der Vollbildansicht.
