# SiliconCut Studio — Sistema de Corte Broadcast para Apple Silicon

O **SiliconCut** é um switcher de vídeo ao vivo nativo para macOS (chips **M1 / M2 / M3 / M4**), inspirado no fluxo de trabalho do **vMix** e construído 100% sobre os frameworks nativos da Apple — sem dependências externas.

## Arquitetura Zero-Copy para Apple Silicon

```text
[AVCaptureSession (NV12)] ─┐
[ScreenCaptureKit (BGRA)] ─┼─▶ CVMetalTextureCache (Zero-Copy Unified Memory)
[AVPlayer / VideoToolbox] ─┤          │
[CoreGraphics CG Titles]  ─┘          ▼
                          ┌───────────────────────────┐
                          │  MetalCompositor (60 fps) │
                          │ • Chroma Key + Despill    │
                          │ • Color Grading + PiP     │
                          │ • Transitions + T-Bar     │
                          │ • Overlays DSK 1..4       │
                          └───────────┬───────────────┘
                    IOSurface CVPixelBufferPool (Zero-Copy)
                  ┌───────────────────┼────────────────────┐
                  ▼                   ▼                    ▼
        [MTKView PVW/PGM &     [AVAssetWriter        [VideoToolbox H.264
         HDMI Fullscreen]    ProRes / HEVC / H.264]   + RTMP Publisher]
```

## Recursos Implementados

- **Mesa de Corte Broadcast (PVW / PGM)**: Corte seco (`CUT`), `FADE`, `WIPE`, `SLIDE`, `ZOOM`, `DIP TO BLACK`, `FTB` (Fade to Black), `QuickPlay` e **T-Bar manual**.
- **4 Canais de Overlay (DSK 1–4)**: Tarjas (Lower-Thirds), Placar Esportivo, Selo Ao Vivo e qualquer entrada sobreposta em tempo real.
- **Entradas Nativas**:
  - Câmeras e Placas de Captura HDMI/UVC (`AVFoundation`, com descoberta automática de dispositivos externos e Continuity Camera).
  - Captura de Tela e Janelas em 60fps (`ScreenCaptureKit`).
  - Mídia / DDR (`AVPlayer` com decodificação por hardware e auto-play ao entrar no ar).
  - Imagens PNG/JPG com transparência alfa.
  - Gerador de Caracteres (GC) nativo em `CoreGraphics/CoreText` editável ao vivo.
  - Gerador SMPTE HD Bars e Color Matte em shader Metal.
- **Processamento em GPU Metal (`Shaders.metal`)**:
  - Conversão `NV12 -> BGRA` em shader.
  - **Chroma Key (Fundo Verde/Azul)** em espaço YCbCr com suavização de borda e supressão de spill.
  - **Color Grading** em tempo real (Exposição, Contraste, Saturação, Temperatura, Gamma).
  - **Transform & PiP / MultiView** (Zoom, Pan, Rotação, Crop, Cantos Arredondados).
- **Mixer de Áudio (`AVAudioEngine` + `vDSP`)**: Faders verticais, VU meters estéreo em dBFS, `Mute`, `Solo`, **AFV (Audio Follow Video)** automático e roteamento de barramentos (`Master`, `Bus A`, `Bus B`).
- **Saídas Profissionais**:
  - **Gravação em Hardware** via Apple Media Engine (**Apple ProRes 422 / 422 HQ**, **HEVC**, **H.264**).
  - **Streaming RTMP Nativo** (`Network.framework` + `VideoToolbox`) para YouTube Live, Twitch ou servidor customizado.
  - **Saída Fullscreen HDMI / Thunderbolt** limpa para monitor secundário ou placa de saída.
- **Web Controller & API HTTP (Porta 8088 — padrão vMix)**:
  - Acesse `http://<IP-DO-MAC>:8088` no iPad ou celular para controlar cortes e overlays por Wi-Fi.
  - Endpoints compatíveis com automação (Bitfocus Companion / Stream Deck):
    - `GET /api?Function=Cut`
    - `GET /api?Function=Fade&Duration=500`
    - `GET /api?Function=PreviewInput&Input=2`
    - `GET /api?Function=OverlayInput1&Input=4`
    - `GET /api/state`

## Como Compilar e Rodar no seu Mac (Apple Silicon)

### Opção 1 — Abrir direto no Xcode (mais rápido)
```bash
cd SiliconCut
open Package.swift
```
Selecione o esquema **SiliconCut** (My Mac — arm64) e pressione **⌘R**.

### Opção 2 — Empacotar como aplicativo `SiliconCut.app`
```bash
cd SiliconCut
chmod +x scripts/build_app.sh
./scripts/build_app.sh
open dist/SiliconCut.app
```

### Opção 3 — Gerar `.xcodeproj` completo com XcodeGen
```bash
brew install xcodegen
xcodegen generate
open SiliconCut.xcodeproj
```

## Atalhos de Teclado Padrão

| Atalho | Ação |
| --- | --- |
| `Espaço` | **CUT** (Corte Seco PVW ↔ PGM) |
| `Return` | **FADE** (Transição suave) |
| `⌘1` – `⌘9` | Selecionar Entrada #1–#9 no Preview |
| `⇧⌘W` / `⇧⌘S` | Wipe Left / Slide |
| `⇧⌘B` | Fade to Black (FTB) |
| `⌘Esc` | Desativar todos os Overlays |
| `⇧⌘R` / `⇧⌘L` | Iniciar/Parar Gravação / Stream RTMP |
| `⌥⌘F` | Alternar Saída Externa HDMI |
