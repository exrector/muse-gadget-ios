# Pal Again — App Store (español)

## Texto promocional

Dale una nueva vida a tu iPhone, iPad o iPod touch como gadget para Muse: llamadas, Hey Muse, chat y hogar inteligente. Sin anuncios ni suscripción.

## Subtítulo (Subtitle)

`SDK client Muse AI`

## Palabras clave

`gadget,asistente,dispositivo,antiguo,reutilizar,voz,chat,avatar,widget,hogar inteligente`

## Descripción

Pal Again le da a tu viejo iPhone o iPad un nuevo trabajo: ser un gadget para tu Muse, con pantalla, micrófono, altavoz, cámara y sensores.

QUÉ ES ESTA APP

El SDK Muse Gadget de código abierto define el protocolo de los gadgets ESP32 y Linux. Pal Again lo implementa de forma independiente en iOS y iPadOS, con el mismo emparejamiento, conexión y comandos. No necesitas soldar nada ni usar el terminal.

Pal Again es un cliente. Tu asistente, tu cuenta y tus conversaciones viven en Muse. La app le da a tu asistente un lugar en tu dispositivo para ver, oír y hablar.

QUÉ HACE

• Un avatar con la cara y el nombre de tu asistente, que se mueve mientras escucha, piensa y habla
• Llamadas de voz y vídeo en directo con Muse (beta), conversación bidireccional y transcripciones en el chat
• Activación «Hey Muse» en la pantalla principal, procesada en el dispositivo
• Chat de texto, fotos, PDF y notas de voz
• Salud de Apple (lectura y escritura), Casa de Apple (iOS/iPadOS 16.2+), Calendario, Recordatorios y temporizadores inteligentes
• Voz a través del altavoz del dispositivo
• Tarjetas y subtítulos en pantalla, y widgets en todos los tamaños que ofrece tu dispositivo
• Comandos que Muse puede usar: cámara, ubicación, sensores de movimiento, vibración, linterna, brillo de pantalla y estado del dispositivo
• Atajos de Apple y dispositivos de la red local, cada uno permitido con un toque en el dispositivo
• Una lista explícita de comandos. iOS no tiene consola, así que Muse no puede ejecutar código arbitrario ni leer archivos arbitrarios
• Control DockKit opcional con un soporte motorizado compatible. En iPhone compatibles, Muse puede medir bajo petición la distancia a una superficie frontal mediante TrueDepth.

Las llamadas requieren una cuenta de Muse con esta función habilitada. Si la app Muse no muestra el botón de llamada, aquí tampoco funcionarán. Las demás funciones siguen disponibles.

QUÉ NECESITAS

• Otro teléfono con la app de Muse y el Modo de desarrollador. Un teléfono con Muse no puede ser su propio gadget
• Tu propio SDK Token de gadgets.muse.ai. Pal Again no incluye uno
• Mantén la app visible para las funciones del gadget. iOS puede suspender la conexión en segundo plano; se restablece al volver. Un soporte y un cargador son ideales.

Confirmado en iPhone 6s con iOS 15.8.8 y en iPad (6.ª generación) con iPadOS 17.7.11, los dispositivos más antiguos con los que hemos podido probar. Se puede instalar en iOS o iPadOS 15 o posterior, así que otros dispositivos podrían funcionar, pero no se han probado. Nos encantaría saber cómo va el tuyo. Disponible en 11 idiomas de interfaz.

TUS DATOS

Sin registro, publicidad, analítica de comportamiento ni seguimiento entre apps. Pal Again se comunica directamente con Muse y solo envía datos de una función cuando la utilizas tú o Muse. iOS solicita los permisos; cada función permanece desactivada hasta que la permites. El token se guarda en el Llavero de iOS.

Tras el emparejamiento, la app pregunta una vez si quieres enviar estadísticas anónimas de pruebas (pasos de uso, funciones, resultados, errores y versiones) e informes de fallos y bloqueos de Apple MetricKit. Nunca incluyen texto del chat, transcripciones, tokens, nombres, archivos, fotos ni audio. Puedes desactivarlos en Ajustes.

POR QUÉ CUESTA ALGO

Compra única, sin suscripciones, publicidad ni compras dentro de la app. Código fuente disponible según las licencias del repositorio: material original de Pal Again, Pal Again Noncommercial and No AI License 1.0; componentes de terceros, sus propias licencias. Puedes compilarlo y firmarlo conforme a esos términos. El precio de la versión lista para instalar cubre el Apple Developer Program, las pruebas en dispositivos antiguos y el desarrollo continuo.

CÓDIGO FUENTE Y SOPORTE

Pal Again: github.com/exrector/muse-gadget-ios
Muse Gadget SDK: github.com/facebookincubator/muse-gadget-sdk

¿Encontraste un error? Usa «Enviar un informe» en Ajustes, o escribe a support@exrector.com.

Pal Again es un proyecto comunitario independiente. Muse y las marcas relacionadas pertenecen a sus respectivos propietarios.

## Novedades (2.2 / App Store)

• Seis nuevos idiomas de interfaz: chino tradicional, coreano, alemán, francés, portugués de Brasil e italiano. Pal Again ya está disponible en 11 idiomas.
• Mejoras en la interfaz de llamadas y los estados durante la conversación.
• Diseños Classic y Modern, con subtítulos de llamada opcionales del servidor en la vista de pantalla completa.
