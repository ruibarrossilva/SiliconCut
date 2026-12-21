import Foundation
import Network
import SiliconCutCore

/// Embedded zero-dependency HTTP server on port 8088 (matching vMix's Web Controller & HTTP API).
/// Allows controlling SiliconCut from iPads, phones, Bitfocus Companion, or Elgato Stream Deck over Wi-Fi.
///
/// Supported endpoints:
/// - `GET /` — Responsive touchscreen Broadcast Web Controller UI
/// - `GET /api?Function=Cut` (or `Fade`, `Wipe`, `Slide`, `Zoom`, `FTB`, `PreviewInput&Input=2`, `OverlayInput1&Input=4`)
/// - `GET /api/state` — Real-time JSON snapshot of Preview, Program, Overlays, Inputs, and Telemetry
public final class WebControllerServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.siliconcut.webcontroller", qos: .userInitiated)
    private weak var store: SwitcherStore?
    public let port: UInt16
    public private(set) var isRunning: Bool = false

    public init(store: SwitcherStore, port: UInt16 = 8088) {
        self.store = store
        self.port = port
    }

    public func start() {
        guard !isRunning else { return }
        do {
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.newConnectionHandler = { [weak self] connection in
                self?.handle(connection: connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    self?.isRunning = true
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            print("[WebControllerServer] Failed to start on port \(port): \(error)")
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            let rawPath = parts.count >= 2 ? String(parts[1]) : "/"

            Task { @MainActor [weak self] in
                guard let self else {
                    connection.cancel()
                    return
                }
                let response = self.route(rawPath: rawPath)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    @MainActor
    private func route(rawPath: String) -> Data {
        guard let store else {
            return Self.httpResponse(status: "503 Service Unavailable", contentType: "text/plain", body: "Store unavailable")
        }

        let comps = URLComponents(string: "http://localhost\(rawPath)")
        let path = comps?.path ?? "/"
        var queryDict: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            queryDict[item.name] = item.value ?? ""
        }

        if path == "/api/state" {
            let payload = StatePayload(
                resolution: store.resolution.rawValue,
                frameRate: store.frameRate.rawValue,
                previewInputNumber: store.input(for: store.previewInputID)?.number ?? 0,
                programInputNumber: store.input(for: store.programInputID)?.number ?? 0,
                ftbActive: store.transition.fadeToBlackActive,
                isRecording: store.telemetry.isRecording,
                isStreaming: store.telemetry.isStreaming,
                inputs: store.inputs.map {
                    StatePayload.InputSummary(
                        number: $0.number,
                        name: $0.name,
                        kind: $0.kind.rawValue,
                        tally: store.tallyState(for: $0.id).rawValue
                    )
                },
                overlays: store.overlays.map { ov in
                    StatePayload.OverlaySummary(
                        channel: ov.id,
                        isVisible: ov.isVisible,
                        inputNumber: store.input(for: ov.inputID)?.number
                    )
                }
            )
            let json = (try? JSONEncoder().encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            return Self.httpResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json)
        }

        if path == "/api" {
            let fn = queryDict["Function"] ?? queryDict["function"] ?? ""
            let result = store.executeAPICommand(function: fn, params: queryDict)
            return Self.httpResponse(status: "200 OK", contentType: "text/plain; charset=utf-8", body: result)
        }

        return Self.httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Self.controllerHTML)
    }

    private static func httpResponse(status: String, contentType: String, body: String) -> Data {
        let bodyData = Data(body.utf8)
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(contentType)\r
        Content-Length: \(bodyData.count)\r
        Access-Control-Allow-Origin: *\r
        Cache-Control: no-store\r
        Connection: close\r
        \r\n
        """
        var response = Data(header.utf8)
        response.append(bodyData)
        return response
    }

    private struct StatePayload: Encodable {
        struct InputSummary: Encodable {
            let number: Int
            let name: String
            let kind: String
            let tally: String
        }
        struct OverlaySummary: Encodable {
            let channel: Int
            let isVisible: Bool
            let inputNumber: Int?
        }
        let resolution: String
        let frameRate: Double
        let previewInputNumber: Int
        let programInputNumber: Int
        let ftbActive: Bool
        let isRecording: Bool
        let isStreaming: Bool
        let inputs: [InputSummary]
        let overlays: [OverlaySummary]
    }

    // Embedded responsive touchscreen Web Controller UI (iPad / iPhone / Browser)
    private static let controllerHTML = """
    <!DOCTYPE html>
    <html lang="pt-BR">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no" />
      <title>SiliconCut Web Controller</title>
      <style>
        * { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
        body { margin: 0; background: #0B0F17; color: #F1F5F9; padding: 14px; }
        header { display: flex; justify-content: space-between; align-items: center; padding-bottom: 12px; border-bottom: 1px solid #1E293B; }
        .badge { padding: 4px 10px; border-radius: 6px; font-size: 12px; font-weight: 700; background: #1E293B; }
        .badge.live { background: #DC2626; color: white; }
        .controls { display: grid; grid-template-columns: repeat(5, 1fr); gap: 8px; margin: 14px 0; }
        button { border: 0; border-radius: 10px; padding: 14px 8px; font-weight: 700; font-size: 14px; color: white; background: #1E293B; cursor: pointer; }
        button:active { transform: scale(0.97); }
        .btn-cut { background: #DC2626; }
        .btn-fade { background: #2563EB; }
        .btn-ftb { background: #334155; }
        .btn-ftb.active { background: #F59E0B; color: #0B0F17; }
        .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 10px; }
        .card { background: #131B2A; border: 2px solid #1E293B; border-radius: 12px; padding: 12px; display: flex; flex-direction: column; gap: 8px; }
        .card.program { border-color: #EF4444; background: #2B1217; }
        .card.preview { border-color: #22C55E; background: #0E261A; }
        .card.overlay { border-color: #F59E0B; }
        .row { display: flex; gap: 6px; }
        .mini { flex: 1; padding: 8px 4px; font-size: 12px; border-radius: 7px; }
      </style>
    </head>
    <body>
      <header>
        <div><strong>SILICONCUT</strong> <span style="opacity:.65">Web Controller</span></div>
        <div id="status" class="badge">CONECTANDO...</div>
      </header>
      <div class="controls">
        <button class="btn-cut" onclick="cmd('Cut')">CUT</button>
        <button class="btn-fade" onclick="cmd('Fade&Duration=500')">FADE</button>
        <button onclick="cmd('Wipe&Duration=500')">WIPE</button>
        <button onclick="cmd('Slide&Duration=500')">SLIDE</button>
        <button id="ftbBtn" class="btn-ftb" onclick="cmd('FTB')">FTB</button>
      </div>
      <div id="inputs" class="grid"></div>
      <script>
        async function cmd(q) { await fetch('/api?Function=' + q); refresh(); }
        async function refresh() {
          try {
            const res = await fetch('/api/state');
            const st = await res.json();
            const badge = document.getElementById('status');
            badge.textContent = st.isStreaming ? 'AO VIVO' : (st.isRecording ? 'GRAVANDO' : st.resolution);
            badge.className = 'badge' + ((st.isStreaming || st.isRecording) ? ' live' : '');
            document.getElementById('ftbBtn').className = 'btn-ftb' + (st.ftbActive ? ' active' : '');
            const grid = document.getElementById('inputs');
            grid.innerHTML = st.inputs.map(inp => `
              <div class="card ${inp.tally}">
                <div style="font-size:12px;opacity:.65">#${inp.number} • ${inp.kind}</div>
                <div style="font-weight:700;font-size:15px">${inp.name}</div>
                <div class="row">
                  <button class="mini" style="background:#15803D" onclick="cmd('PreviewInput&Input=${inp.number}')">PVW</button>
                  <button class="mini" style="background:#B91C1C" onclick="cmd('Cut&Input=${inp.number}')">PGM</button>
                  <button class="mini" style="background:#B45309" onclick="cmd('OverlayInput1&Input=${inp.number}')">OV1</button>
                </div>
              </div>
            `).join('');
          } catch {}
        }
        refresh();
        setInterval(refresh, 750);
      </script>
    </body>
    </html>
    """
}
