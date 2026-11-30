# barcode-headless

`barcode-headless` is an autonomous, lightweight background daemon written in Go for interfacing with serial barcode scanners (such as the Honeywell Hyperion 1300g handheld scanner) and streaming decoded barcode events in real-time over **WSBroker** using secure mTLS (mutual TLS) connections.

---

## Table of Contents

- [Overview](#overview)
- [Key Features](#key-features)
- [System Architecture](#system-architecture)
  - [Context Diagram](#context-diagram)
  - [Scan Processing Sequence Diagram](#scan-processing-sequence-diagram)
  - [Component Architecture Diagram](#component-architecture-diagram)
- [Hardware Setup & Drivers](#hardware-setup--drivers)
- [Configuration](#configuration)
  - [TOML Configuration Schema](#toml-configuration-schema)
  - [Example `barcode-headless.toml`](#example-barcode-headlesstoml)
- [Supported Symbologies & AIM Identifiers](#supported-symbologies--aim-identifiers)
- [Event Protocol & JSON Payloads](#event-protocol--json-payloads)
  - [1. Barcode Read Event (`barcode/read`)](#1-barcode-read-event-barcoderead)
  - [2. Metadata Query (`barcode/get_device_metadata`)](#2-metadata-query-barcodeget_device_metadata)
  - [3. Metadata Response (`barcode/device_metadata_response`)](#3-metadata-response-barcodedevice_metadata_response)
- [Building & Installation](#building--installation)
- [Running the Daemon](#running-the-daemon)
- [Testing](#testing)
- [Project Structure](#project-structure)
- [License](#license)

---

## Overview

In automated library environments, circulation desks, self-checkout kiosks, and returns stations, barcode scanners are frequently connected via USB Serial Emulation (RS-232 / Virtual COM port). `barcode-headless` continuously listens on configured serial ports, buffers raw byte streams until line delimiters are detected, strips AIM symbology identifiers (ISO/IEC 15424), applies configurable debouncing to suppress rapid accidental multi-scans, and publishes structured events to target WebSocket broker channels.

---

## Key Features

- **Continuous Event Streaming**: Reads serial barcode scans asynchronously and dispatches `barcode/read` events across subscribed WebSocket channels.
- **Unidirectional Event-Driven Design**: Pure push model — barcode scans are transmitted immediately with zero polling latency or write overhead.
- **Hardware Agnostic Serial Engine**: Fully configurable baud rates, data bits, stop bits, parity (none, odd, even, mark, space), and custom delimiters (`\r`, `\n`, `\r\n`).
- **AIM Symbology Parsing**: Automatically detects and strips AIM symbology prefixes (e.g. `]C1` for Code 128 / GS1-128, `]A0` for Code 39, `]E0` for EAN/UPC, `]d2` for Data Matrix, `]Q1` for QR Code) while extracting the standard symbology name.
- **Heuristic Fallback Detection**: Accurately classifies non-AIM raw barcodes into EAN-8, EAN-13, UPC-A, ITF-14, or generic Code 128 / Code 39.
- **Debouncing & Duplicate Suppression**: Configurable time window (in milliseconds) to suppress rapid duplicate scans of the same barcode.
- **Automatic Reconnection**: Automatically detects disconnected USB-to-serial ports and retries connection on configurable intervals without restarting the daemon.
- **Multi-Reader Support**: Concurrently handles multiple physical or virtual serial barcode scanners with dedicated channel routing.
- **Enterprise mTLS Security**: Built-in certificate management via MiniVault, local files, environment variables, or ACME through `certloader`.

---

## System Architecture

### Context Diagram

```mermaid
flowchart TD
    subgraph Hardware ["Hardware Layer"]
        HW1["Honeywell Hyperion 1300g\n(COM3 / 9600 baud)"]
        HW2["Secondary Barcode Scanner\n(COM4 / 115200 baud)"]
    end

    subgraph Daemon ["barcode-headless Daemon"]
        PortOpener["Serial Port Opener\n(go.bug.st/serial)"]
        Registry["BarcodeReaderRegistry"]
        Inst1["Reader Instance 1\n(Debounce + AIM Parser)"]
        Inst2["Reader Instance 2\n(Debounce + AIM Parser)"]
        Dispatcher["BarcodeWsBrokerDispatcher"]
        WSClient["WSBroker Client\n(mTLS / Certloader)"]

        HW1 -->|RS-232 / USB Serial| PortOpener
        HW2 -->|RS-232 / USB Serial| PortOpener
        PortOpener --> Inst1
        PortOpener --> Inst2
        Registry --> Inst1
        Registry --> Inst2
        Inst1 -->|BarcodeReadData| Dispatcher
        Inst2 -->|BarcodeReadData| Dispatcher
        Dispatcher --> WSClient
    end

    subgraph Infrastructure ["Broker & Clients Layer"]
        WSBroker["WSBroker\n(WebSocket Broker with mTLS)"]
        DeskApp["Circulation Desk Application\n(RFIDex / Alma Integration)"]
        SelfCheck["Self-Checkout Kiosks\n(SIP2 / Automated Returns)"]
        Analytics["Inventory / Logging Service"]

        WSClient <-->|mTLS / WebSocket| WSBroker
        WSBroker -->|barcode/read\nchannel: mediathek01| DeskApp
        WSBroker -->|barcode/read\nchannel: kiosk01| SelfCheck
        WSBroker -->|barcode/read\nchannel: all| Analytics
    end
```

### Scan Processing Sequence Diagram

```mermaid
sequenceDiagram
    autonumber
    participant Scanner as Honeywell Barcode Scanner
    participant Reader as BarcodeReaderInstance
    participant Parser as AIM Symbology Parser
    participant Debounce as Debounce Filter
    participant Dispatcher as BarcodeWsBrokerDispatcher
    participant WSBroker as WSBroker (WebSocket)
    participant Client as Subscribed Client (UI / Kiosk)

    Note over Scanner, Reader: Hardware Scan Triggered
    Scanner->>Reader: Serial Byte Stream (e.g. "]C13012345678\r\n")
    Reader->>Reader: Buffer bytes until delimiter ("\r" / "\n")
    Reader->>Parser: ParseSymbology(raw, stripAIM=true, trimWS=true)
    Parser-->>Reader: cleanBarcode="3012345678", symbology="Code 128 / GS1-128"
    Reader->>Debounce: Check lastScanNano vs debounce_ms (300ms)
    alt Within Debounce Window (Duplicate)
        Debounce-->>Reader: Suppress duplicate scan
    else Valid New Scan
        Debounce-->>Reader: Accept scan & update totalScans counter
        Reader->>Dispatcher: onScan(BarcodeReadData)
        loop For each configured target channel
            Dispatcher->>WSBroker: Send RawEvent("barcode/read", channel, payload)
            WSBroker->>Client: Broadcast event to subscribers
        end
    end

    Note over Client, Dispatcher: Diagnostic Metadata Query
    Client->>WSBroker: Send "barcode/get_device_metadata"
    WSBroker->>Dispatcher: Route metadata query event
    Dispatcher->>Reader: GetMetadata()
    Reader-->>Dispatcher: Return status, deviceType, port, totalScans, lastScanTime
    Dispatcher->>WSBroker: Send "barcode/device_metadata_response" (RefID preserved)
    WSBroker->>Client: Deliver diagnostic response
```

### Component Architecture Diagram

```mermaid
classDiagram
    class BarcodeReaderRegistry {
        -sync.RWMutex mu
        -map readers
        -slice order
        +RegisterReader(inst)
        +GetReader(readerID) BarcodeReaderInstance
        +GetAllReaders() []BarcodeReaderInstance
        +GetDefaultReader() BarcodeReaderInstance
        +StartAll(ctx, callback) error
        +StopAll()
    }

    class BarcodeReaderInstance {
        -ReaderConfig config
        -zLogger logger
        -PortOpener portOpener
        -string status
        -int64 totalScans
        -time.Time lastScanTime
        +Start(ctx, onScan) error
        +Stop()
        +GetStatus() string
        +GetMetadata() BarcodeDeviceMetadataResponseData
        -connectAndRead(ctx, onScan) error
        -processBuffer(buf, delim, onScan)
        -handleScannedRaw(raw, onScan)
    }

    class ReaderConfig {
        +string ID
        +string DeviceID
        +string DeviceType
        +string Port
        +int BaudRate
        +int DataBits
        +int StopBits
        +string Parity
        +string Delimiter
        +bool TrimWhitespace
        +bool StripAIMID
        +int DebounceMs
        +[]string Channels
        +bool Enabled
        +int ReconnectSec
        +ApplyDefaults()
        +ParseSerialMode() serial.Mode
    }

    class BarcodeWsBrokerDispatcher {
        -string clientName
        -[]string globalChannels
        -BarcodeReaderRegistry registry
        -ClientInterface broker
        +Connect(ctx) error
        +DispatchScan(ctx, scan)
        +CollectAllChannels() []string
        +ChannelsForReader(readerID) []string
        +Close() error
        -handleIncomingEvent(raw)
        -handleMetadataQuery(raw)
        -sendMetadataResponse(orig, target, data)
    }

    BarcodeReaderRegistry "1" o-- "*" BarcodeReaderInstance : manages
    BarcodeReaderInstance "1" *-- "1" ReaderConfig : configured by
    BarcodeWsBrokerDispatcher "1" --> "1" BarcodeReaderRegistry : queries
```

---

## Hardware Setup & Drivers

`barcode-headless` is optimized for Honeywell serial handheld scanners (e.g. **Honeywell Hyperion 1300g-2**). The `honeywell/` directory contains:
- `Honeywell_Hyperion_1300G_Scanner_User_Guide_EN.pdf`: Full hardware reference manual.
- `HSM USB Serial Driver version 3.5.40_WHQL.zip`: Windows WHQL-certified USB Serial Emulation driver.
- `USB Serial Emulation Codes.pdf`: Programming barcodes to switch the scanner between USB Keyboard HID mode and USB Serial COM emulation mode.

### Honeywell 1300g Quick Configuration
1. Scan the **"USB Serial Emulation"** programming barcode from `honeywell/USB Serial Emulation Codes.pdf`.
2. Connect the USB cable. On Windows, verify the scanner appears under *Device Manager* as a virtual COM port (e.g. `COM3`). On Linux, verify `/dev/ttyUSB0` or `/dev/ttyACM0`.
3. Default serial parameters: `9600 baud`, `8 data bits`, `1 stop bit`, `no parity`, line terminator `\r` (CR).

---

## Configuration

### TOML Configuration Schema

| Key | Type | Description | Default |
|-----|------|-------------|---------|
| `name` | string | Unique client identifier for WSBroker authentication | `"barcode:headless:01"` |
| `wsbroker` | string | WebSocket endpoint URL of the WSBroker server | `"https://localhost:8765"` |
| `channels` | list(string) | Global broadcast channels | `["barcode"]` |
| `read_limit` | int | Maximum WebSocket frame read limit in bytes | `0` (unlimited) |
| `clienttls` | table | TLS / mTLS configuration (MiniVault, File, Dev, Env, ACME) | MiniVault config |
| `readers` | list(table) | Array of serial reader configurations | (see below) |

#### Reader Configuration Table (`[[readers]]`)

| Field | Type | Description | Default |
|-------|------|-------------|---------|
| `id` | string | Unique reader identifier | `"barcode-reader-01"` |
| `device_id` | string | Hardware device identifier | Reader ID |
| `device_type` | string | Model / hardware type label | `"honeywell-1300g"` |
| `port` | string | Serial port path (`COM3`, `/dev/ttyUSB0`, `/dev/ttyACM0`) | — |
| `baud_rate` | int | Baud rate | `9600` |
| `data_bits` | int | Serial data bits (7 or 8) | `8` |
| `stop_bits` | int | Serial stop bits (1 or 2) | `1` |
| `parity` | string | Parity: `"none"`, `"odd"`, `"even"`, `"mark"`, `"space"` | `"none"` |
| `delimiter` | string | Expected line terminator | `"\r"` |
| `trim_whitespace` | bool | Strip leading/trailing control characters & spaces | `true` |
| `strip_aim_id` | bool | Strip AIM 3-character prefix (e.g. `]C1`) | `true` |
| `debounce_ms` | int | Duplicate scan suppression window in milliseconds | `300` |
| `channels` | list(string) | Dedicated broadcast channels for this reader | Global channels |
| `enabled` | bool | Enable/disable reader instance | `true` |
| `reconnect_sec` | int | Reconnection retry interval in seconds | `3` |

### Example `barcode-headless.toml`

```toml
name = "mediathek:barcodereader:01"
wsbroker = "websocket-broker.k8s-tls.ub.unibas.ch"
channels = ["mediathek01"]

[clienttls]
type = "minivault"

[clienttls.minivault]
baseurl = "https://minivault.grpc-system.k8s.ub.unibas.ch/api/v1"
parenttoken = "%%PARENT_TOKEN%%"
tokentype = "client_cert"
tokenpolicies = ["wsbroker.client"]
certtype = "client_cert"
uris = ["wsbroker:client:mediathek:barcodereader:01", "wsbroker:channel:mediathek01"]
ca = ["certs/minivault_switch.ca.pem", "certs/minivault.ca.pem"]
usesystempool = false

[[readers]]
id = "honeywell-01"
device_id = "honeywell-1300g-01"
device_type = "honeywell-1300g"
port = "COM3"
baud_rate = 9600
data_bits = 8
stop_bits = 1
parity = "none"
delimiter = "\r"
trim_whitespace = true
strip_aim_id = true
debounce_ms = 300
channels = ["mediathek01"]
read_only = true
enabled = true
reconnect_sec = 3
```

---

## Supported Symbologies & AIM Identifiers

`barcode-headless` implements standard **ISO/IEC 15424** AIM Symbology parsing:

| AIM Code | Symbology Name | Typical Example |
|----------|----------------|-----------------|
| `]A0` | Code 39 | `]A0BOOK-12345` |
| `]B0` | Telepen | `]B0123456` |
| `]C1` | Code 128 / GS1-128 | `]C1301012345678` |
| `]d2` | Data Matrix | `]d2DATA-MATRIX-VAL` |
| `]E0` | EAN / UPC | `]E07612345678901` |
| `]F0` | Codabar | `]F0A123456B` |
| `]G0` | GS1 DataBar | `]G00109501101530003` |
| `]I0` | Interleaved 2 of 5 (ITF) | `]I01234567890` |
| `]L0` | PDF417 | `]L0PDF417-PAYLOAD` |
| `]Q1` | QR Code | `]Q1https://example.org` |
| `]z0` | Aztec Code | `]z0AZTEC-DATA` |

---

## Event Protocol & JSON Payloads

### 1. Barcode Read Event (`barcode/read`)

Broadcast whenever a barcode is scanned and validated.

```json
{
  "readerId": "honeywell-01",
  "barcode": "301012345678",
  "itemId": "301012345678",
  "symbology": "Code 128 / GS1-128",
  "raw": "]C1301012345678\r",
  "timestamp": "2026-11-30T12:00:00Z",
  "deviceId": "honeywell-1300g-01",
  "deviceType": "honeywell-1300g"
}
```

### 2. Metadata Query (`barcode/get_device_metadata`)

Sent by client applications to query diagnostic and operational status.

```json
{
  "readerId": "honeywell-01"
}
```

### 3. Metadata Response (`barcode/device_metadata_response`)

Response sent back to the requesting client.

```json
{
  "readerId": "honeywell-01",
  "status": "connected",
  "deviceId": "honeywell-1300g-01",
  "deviceType": "honeywell-1300g",
  "port": "COM3",
  "baudRate": 9600,
  "description": "honeywell-1300g on COM3 (9600 baud, 8 data bits, none parity)",
  "totalScans": 42,
  "lastScanTime": "2026-11-30T12:00:00Z"
}
```

---

## Building & Installation

Ensure Go 1.27+ is installed.

```bash
# Clone or navigate to the repository
cd C:\daten\go\dev\barcode-headless

# Download dependencies
go mod download

# Build binary
go build -o barcode-headless.exe ./cmd/barcode-headless
```

---

## Running the Daemon

```bash
# Run with embedded default configuration
./barcode-headless.exe

# Run with explicit TOML configuration file
./barcode-headless.exe -config config/barcode-headless.toml
```

---

## Testing

Run unit tests and verification suite:

```bash
go test -v ./...
```

---

## Project Structure

```
C:\daten\go\dev\barcode-headless
├── .gitignore                      # Git ignore rules for Go and OS artifacts
├── LICENSE                         # Apache License 2.0 (info-age GmbH, Basel)
├── README.md                       # English documentation and architecture diagrams
├── go.mod                          # Go module definition
├── go.work                         # Go workspace configuration
├── certs/                          # mTLS CA certificate files
├── cmd/
│   └── barcode-headless/           # Daemon entrypoint and config loader
│       ├── config.go
│       ├── config_test.go
│       └── main.go
├── config/                         # Embedded TOML configuration
│   ├── barcode-headless.toml
│   └── embed.go
├── docs/                           # Extended technical documentation
│   └── barcode-headless.md
├── honeywell/                      # Hardware manuals, drivers, and setup codes
│   ├── Honeywell_Hyperion_1300G_Scanner_User_Guide_EN.pdf
│   ├── HSM USB Serial Driver version 3.5.40_WHQL.zip
│   └── USB Serial Emulation Codes.pdf
└── pkg/
    └── barcodescanner/             # Serial port driver & dispatcher library
        ├── dispatcher.go           # WSBroker event publishing and routing
        ├── dispatcher_test.go
        ├── reader_instance.go      # Serial port communication & buffering loop
        ├── reader_registry.go      # Multi-scanner lifecycle registry
        ├── scanner.go              # Serial mode configuration & PortOpener
        ├── scanner_test.go
        ├── symbology.go            # AIM symbology parser (ISO/IEC 15424)
        └── symbology_test.go
```

---

## License

Copyright 2026 info-age GmbH, Basel

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
