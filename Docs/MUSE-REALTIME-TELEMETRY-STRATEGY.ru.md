# Стратегия передачи телеметрии позиции Muse в реальном времени

> Исследовательский черновик: перечисленные варианты push-транспорта не являются подтверждённым API Muse и не включены в текущую реализацию. Для фактических измерений используйте актуальное руководство DockKit и журнал испытаний.

Дата: 30 декабря 2026. Код: `d47ea7e` (ветка `fix/dockkit-continuous-turns`).
Платформа: iPhone 15 Pro Max, iOS 27.4, Insta360 Flow 2 Pro 5.50.80.

---

## 1. Проблема: почему сейчас ассистент «слепой»

Сейчас канал Gadget API работает **только по запросу**:

```
Muse → dock.status          → Pal Again → snapshot → Muse
Muse → dock.telemetry       → Pal Again → 60-с буфер (pull) → Muse
Muse → любая команда        → ответ + dock_live (snapshot)
```

`dock_live` добавляется к **каждому ответу** автоматически при включённом
разрешении — это снимок в момент ответа, не поток. Muse получает позицию
только тогда, когда **сам что-то спрашивает**.

Нет механизма `link.event` или аналогичного push-сообщения от гаджета
в контекст активного звонка. Это подтверждено поиском по `MuseRuntime.swift`:
transport знает только `link.result` (ответ на команду).

---

## 2. Что сейчас уже есть (не нужно изобретать)

| Механизм | Частота | Содержимое | Доступен Muse? |
|---|---|---|---|
| `dock_live` на любом ответе | При каждом вызове | yaw/pitch/speed/age/events | ✅ да |
| `dock.status` + `since_seq` | Poll по запросу | mode, angles, motion_log (1 Гц + edges) | ✅ да |
| `dock.telemetry` (cursor) | Pull, 60 с окно | всё: motion, tracking, vision, stand_health | ✅ да |
| `motion.snapshot` | По запросу | IMU телефона (не DockKit) | ✅ да |
| `stand_health` в telemetry | ≈1 Гц в буфере | состояние, gravity_x/y/z, imu pitch/roll | ✅ да |
| `dock.watch` | Ждёт до 12 с | изменение сцены | ✅ да, но разово |

**Вывод:** данные есть. Проблема — Muse не получает их между командами.

---

## 3. Анализ вариантов из робототехники

### Паттерн A — Polling loop (опрос по таймеру)
Используется в промышленных ПЛК, ROS1 subscriber при низкой частоте.

```
Muse запускает dock.watch → ждёт событие → получает → снова dock.watch
```

**Проблема для нас:** `dock.watch` ждёт **изменение сцены** (человек
появился/исчез), а не позицию. Muse не может делать poll в фоне — он
реагирует только на входящие запросы или события своего сервера.

**Частично применим** через `dock.status since_seq` внутри `dock.sequence`
с `async=true`: Muse запускает асинхронную цепочку движений и между шагами
делает `dock.status since_seq=N` для коррекции.

---

### Паттерн B — Event-driven с логом (лог состояний)
Используется в ROS2 bag, robotics event streams, PLC historian.

**Уже реализован** в `PalDockLiveTelemetry`:
- 60-секундное окно, 4096 записей
- типы: `motion`, `stand_health`, `motion_intent`, `motion_result`,
  `motion_step`, `tracking_subject`, `vision_face`
- курсор для инкрементного чтения

**Как использовать правильно:**
1. Muse запускает `dock.sequence` с `async=true` → получает `started_seq`
2. Затем периодически вызывает `dock.status since_seq=<N>` → получает
   `motion_log` с накопленными событиями
3. `dock_live` на **каждом** таком ответе даёт свежий снимок позиции

Это паттерн **«лог с курсором»** — стандартная практика систем реального
времени (InfluxDB, ROS bag, Kafka). Muse не пропускает события даже при
задержках ответа.

---

### Паттерн C — Shared memory / мгновенное состояние
Используется в real-time robotics (Linux RT, Zephyr RTOS, `mraa`).

**Аналог в нашей архитектуре:** `dock_live`. Это «атомарный читаемый
регистр» — содержимое `PalDockLiveTelemetry.liveFrame()` в момент ответа.

Поля: `yaw_deg`, `pitch_deg`, `yaw_deg_s`, `pitch_deg_s`, `age_ms`,
`stand_health`, `accessory_event`.

**Вывод:** `dock_live` — это shared memory, только читается при pull,
не push. Для управления алгоритмами движения этого **достаточно**, если
Muse правильно читает его после каждого шага `dock.sequence`.

---

### Паттерн D — Файловый лог (для анализа и обучения)
Используется в robotics: ROS bag, OpenPilot logs, Tesla Autopilot logs.

**Уже реализован** для Debug: `PalDockRaw.jsonl` (120 с, 16000 записей)
через флаг `--pal-dock-usb-trace`.

**Для продакшена** не нужен — `dock.telemetry` с курсором выполняет ту же
роль внутри канала Muse.

---

### Паттерн E — Reactive / push (идеальный, но недоступен)
ROS2 topic subscriber, WebSocket stream, Kafka consumer.

**Статус:** `link.result` — единственный транспорт. `MuseRuntime.swift` не
имеет `link.event`. Нет способа «разбудить» Muse mid-turn и передать ему
новое состояние без его запроса.

**Вывод:** push сейчас архитектурно невозможен без изменений сервера Muse.
Это не bug — это дизайн системы. Не нужно имитировать push, рассылая
сообщения в чат или злоупотребляя `dock.watch`.

---

## 4. Стратегия: «командный контроллер с курсором»

Это стандартная роботехническая модель **«supervisor + feedback loop»**:

```
                    ┌──────────────────────────────────┐
                    │             Muse                 │
                    │  plan → command → read → adjust  │
                    └──────────┬───────────────────────┘
            dock.sequence      │          dock.status since_seq
            async=true         │          + dock_live
                               ▼
                    ┌──────────────────────────────────┐
                    │          Pal Again               │
                    │  PalDockSequence → motors        │
                    │  PalDockLiveTelemetry (60 с)     │
                    │  motion_log (1 Гц + edges)       │
                    │  dock_live (snapshot)            │
                    └──────────────────────────────────┘
```

### Алгоритм для Muse:

**Шаг 1 — подготовка**
```
dock.status → читаем: mode, yaw_deg, pitch_deg, latest_seq
              сохраняем: start_seq = latest_seq
```

**Шаг 2 — команда с async**
```
dock.sequence {
  steps: [...],
  finish: "follow" | "hold" | "restore",
  async: true
}
→ ответ: { accepted: true, started_seq: N }
```

**Шаг 3 — feedback loop**
```
loop {
  dock.status { since_seq: last_seq }
  → из ответа читаем:
      dock_live.yaw_deg, dock_live.pitch_deg    -- свежая позиция
      dock_live.yaw_deg_s, dock_live.pitch_deg_s -- скорость
      dock_live.age_ms                          -- свежесть замера
      dock_live.stand_health                    -- состояние
      motion_log                                -- события между опросами
      latest_seq → обновляем last_seq

  если нужна коррекция → новый dock.sequence или dock.look
  если движение завершено (motion_log содержит motion_result) → выход
}
```

**Шаг 4 — реакция на события**
```
Из motion_log обрабатываем:
  motion_result.success = true|false
  motion_result.reason = "at_target"|"hold"|"interrupted"|"fault"
  motion_step.action    = текущий шаг последовательности
  stand_health.state    = "receiving"|"paused"|"disconnected"
```

---

## 5. Конкретные рецепты алгоритмов

### Алгоритм «следи за мной и двигайся по триггеру»

Задача: Muse всегда знает позицию и запускает движение при команде.

```
1. dock.status → запомнить текущий yaw_deg, pitch_deg
2. При команде "повернись к X":
   a. dock.sequence { steps:[{yaw: delta}], async:true }
   b. после accepted=true сразу dock.status since_seq=started_seq
   c. из dock_live читать yaw_deg каждые ~0.5 с
   d. при motion_result в motion_log — проверить arrived/at_target
3. Вернуться к слежению: dock.look {direction:"follow"}
```

### Алгоритм «патрулирование по точкам» (robotics waypoint following)

```
dock.sequence {
  steps: [
    {yaw: -45},          // точка A
    {wait_s: 1.5},       // пауза, наблюдение
    {yaw: 0},            // обратно к центру
    {track: "follow"},
    {wait_for: "face", timeout_s: 5},  // ждём лицо
    {yaw: 45},           // точка B
    {wait_s: 1.5},
    {home: "start"}      // возврат в исходную
  ],
  finish: "follow",
  async: true
}
```

### Алгоритм «реакция на угол» (condition-based control)

Проблема: Muse не знает, что подставка повернулась «сама» (человек сдвинулся).
Решение: читать `dock.status since_seq` и сравнивать позицию:

```
Если yaw_deg изменился более чем на 20° за 2 вызова → человек сильно сместился.
Если stand_health = "paused" → кнопка выключена, команды бесполезны.
Если motion_log содержит motion_fault → последнее движение не удалось.
```

### Алгоритм «быстрая реакция без потери позиции»

Для команд с малой задержкой (< 300 мс) использовать `dock_live`:

```
На каждой команде Muse (любой!) → dock_live приходит автоматически.
Muse должен читать dock_live.yaw_deg из КАЖДОГО ответа, не только dock.status.
```

Это позволяет Muse знать позицию «бесплатно» — без лишнего dock.status.

---

## 6. Что нужно реализовать в коде

### Приоритет 1: `dock_live` в `dock.status` ответе (уже есть, проверить)

`liveDockFrame` вызывается в `IOSCommandRegistry.swift:1161`. Убедиться,
что `dock.status` тоже получает `dock_live`. Сейчас оно добавляется
к **любому** успешному ответу команды.

### Приоритет 2: расширить `motion_log` событиями позиции

Сейчас `motion_log` содержит edge-события (motion_intent/result/step).
Добавить опциональный режим `pose_snapshots: true` в `dock.sequence` —
1-секундные снимки позиции **во время движения** (только пока шаги активны).

Это позволит Muse видеть траекторию, не делая отдельных `dock.status` запросов.

```swift
// В MuseDock.swift: при записи motion_step дополнительно пишем позицию
if trackingMotionPoseSnapshots {
    recordDockFeedback("motion_pose", [
        "seq": motionSerial,
        "yaw_rad": position.y,
        "pitch_rad": position.x,
        "yaw_rad_s": velocity.y,
        "pitch_rad_s": velocity.x
    ])
}
```

### Приоритет 3: `dock.status` автозапись состояния в motion_log

При `since_seq` добавлять в motion_log явную запись `stand_health` текущего
момента (не только из буфера телеметрии). Так Muse при каждом poll видит
«живое» состояние, а не только события прошлого.

### Приоритет 4: условный запуск алгоритма через `dock.sequence wait_for`

Уже реализован `wait_for: face|empty|speaker`. Добавить `wait_for: position`
с параметром `yaw_deg_gt/lt` — ждать пока yaw не выйдет за порог:

```json
{"track":"follow"},
{"wait_for":"empty","timeout_s":8},
{"gesture":"sleepy"}
```

Это позволяет писать реактивные алгоритмы, которые запускаются не по команде
Muse, а по **физическому событию на подставке**.

---

## 7. Граница: что НЕЛЬЗЯ делать

| Нельзя | Почему |
|---|---|
| Спамить `dock.watch` в цикле | Одно ожидание, 12 с, блокирует слот |
| Отправлять события в чат | Загрязняет разговор, не попадает в контекст модели |
| Писать позицию в файл и «зашивать в приложение» | Нет файлового сервера на стороне Muse; `sandbox:/workspace` недоступен без явной передачи |
| Использовать `--pal-dock-usb-trace` в продакшене | Debug-only флаг |
| Запускать второй dock.sequence пока первый не завершён | `dock_busy` ошибка |
| Имитировать push через `notification.*` | Нарушает intent разговора |

---

## 8. Итоговая архитектура передачи позиции

```
                   MUSE (сервер)
                        │
              ◄── каждый ответ ──►
            dock_live (snapshot)
              yaw/pitch/speed/age
                        │
                        │  dock.status since_seq (poll ~0.5-1 Гц)
                        │  dock.telemetry cursor (история 60 с)
                        │
                   PAL AGAIN
                   MuseDock.swift
                        │
              DockKit (Apple SDK)
                 setOrientation()
                 motionStates stream
                 trackingStates stream
                        │
              Insta360 Flow 2 Pro
              Belkin MMA008
```

**Итог:** реальное время достигается через:
1. `dock_live` — снимок при каждой команде (бесплатно)
2. `dock.status since_seq` — инкрементный лог между командами
3. `dock.sequence async=true` — Muse не блокируется во время движения
4. `motion_log edges` — события завершения каждого шага без опроса

Это паттерн **«supervisor loop»** из ROS2 / промышленной автоматики,
адаптированный под pull-only транспорт Gadget API.

---

## 9. Следующие шаги

| # | Задача | Файл | Приоритет |
|---|---|---|---|
| 1 | Убедиться что `dock_live` добавляется и к `dock.status` ответу | `IOSCommandRegistry.swift:340` | 🔴 сейчас |
| 2 | Добавить `pose_snapshots` опцию в `dock.sequence` | `MuseDock.swift` | 🟡 следующий |
| 3 | Написать системный промпт Muse с правилом «читай dock_live из каждого ответа» | `IOSCommandRegistry.swift:MuseDeviceDescription.guide` | 🔴 сейчас |
| 4 | Добавить `wait_for: "position"` условие в `PalDockSequence` | `MuseDock.swift` | 🟢 позже |
| 5 | Документировать паттерн supervisor loop для Muse skills | новый файл | 🟡 следующий |
