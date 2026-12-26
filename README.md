# cm01-display

![Python](https://img.shields.io/badge/Python-3.10+-3776AB?style=flat-square&logo=python&logoColor=white)
![Java](https://img.shields.io/badge/Java-ED8B00?style=flat-square&logo=openjdk&logoColor=white)
![PowerShell](https://img.shields.io/badge/PowerShell-5391FE?style=flat-square&logo=powershell&logoColor=white)
![Android](https://img.shields.io/badge/Android-11-3DDC84?style=flat-square&logo=android&logoColor=white)
![CI](https://img.shields.io/github/actions/workflow/status/regebbu1/cm01-display/ci.yml?style=flat-square&label=CI)
![License](https://img.shields.io/badge/License-MIT-green?style=flat-square)

[English](#english) | [한국어](#한국어)

---

## English

Use the **TRYX Panorama 360 2025 (`cm01`, Android 11)** AIO cooler screen as an extra Windows monitor (`2240x1080 @ 60Hz`) over USB ADB. No APK install, no root, no firmware changes.

It captures a Windows display with FFmpeg (`ddagrab`), encodes it with NVIDIA `h264_nvenc` (Baseline), sends it over ADB to a small Java receiver running via `app_process` on the cooler (`OMX.rk.video_decoder.avc`), and renders it onto a `SurfaceControl` overlay. Stopping or pausing removes the overlay and brings back the stock TRYX screen right away.

Tested on: Windows 11, NVIDIA GPU (`h264_nvenc`), TRYX Panorama 360 2025 (`cm01`, Android 11).

### Quick Start (Recommended)

1. Install **[Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver)** and configure a `2240x1080 @ 60Hz` extended display on Windows. (`src/cm01_tray.ps1` specifically looks for a display matching `*Virtual Display Driver*`.)
2. Download **`cm01-display-v1.0.0-win64.zip`** from [Releases](https://github.com/regebbu1/cm01-display/releases/tag/v1.0.0) and extract it. (`bin/cm01_h264.jar` is already included.)
3. Double-click **`setup.bat`**. It automatically checks and installs Python, FFmpeg, and ADB via `winget`, and verifies `bin/cm01_h264.jar` and `adb devices`.
4. Double-click **`Start-CM01-Display.vbs`** to run it in the system tray. (Use `Start-CM01-Display-Console.cmd` if you want to see logs.)

### Notes

- Expect about **0.2s of latency** end-to-end (capture, encode, USB ADB transfer, decode). Fine for stats, Discord, music, or video, not great as a main gaming screen.
- Runs via `app_process` + `SurfaceControl` under normal shell (`uid=2000`) because `cm01` firmware blocks APK installs. Nothing is installed or flashed to system partitions, so stopping the process or rebooting restores the stock screen.
- If `2240x1080 @ 60Hz` is not listed by default after installing Virtual Display Driver, add it to `vdd_settings.xml`.
- Continuous 60fps capture keeps an NVENC session open and raises idle GPU power slightly (switch to `30 fps` in the tray menu to reduce load).
- Tested only on `product:cm01` (Rockchip `rk356x`, Android 11, `armeabi-v7a`). Panorama SE (`cm01_se`) is untested and not matched by the `product:cm01` filter.
- Runs as a hidden tray app (`Start-CM01-Display.vbs`). You can toggle streaming, switch between `30`/`60 fps` and `5M`/`8M`/`12M` bitrate (saved to `config.json`), and toggle launch-at-startup from the tray menu.
- Auto-reconnects after USB replug, sleep/wake, or process crashes.

### Manual Requirements & Build (Optional)

- Windows 10/11, NVIDIA GPU with `h264_nvenc`
- [VirtualDrivers/Virtual-Display-Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) (`2240x1080 @ 60Hz`, required)
- Python 3.10+, FFmpeg (`ddagrab` + `h264_nvenc`), ADB (`platform-tools`) on `PATH`
- To rebuild `bin/cm01_h264.jar` from source (requires JDK and Android SDK):
  ```powershell
  powershell -ExecutionPolicy Bypass -File build_receiver.ps1
  ```

### Files

| File | Description |
| --- | --- |
| `setup.bat` / `setup.ps1` | One-click setup script that checks/installs Python, FFmpeg, ADB via `winget` and downloads `bin/cm01_h264.jar` if missing. |
| `android/Cm01H264Receiver.java` | H.264 receiver executed on `cm01` via `app_process`. Decodes with `OMX.rk.video_decoder.avc` and draws onto a `SurfaceControl` overlay. |
| `build_receiver.ps1` | Compiles and dexes `Cm01H264Receiver.java` into `bin/cm01_h264.jar` using JDK and the Android SDK. |
| `src/stream_h264.py` | Captures the Windows display via FFmpeg (`ddagrab`), encodes with `h264_nvenc`, and streams to the cooler over TCP/ADB. |
| `src/cm01_tray.ps1` | Windows system tray app for start/stop, FPS/bitrate switching, auto-reconnect, and startup shortcut toggle. |
| `config.json` | Default settings for `fps`, `bitrate`, `bufsize`, `port`, `capture`, `adb_path`, and `python_path`. |
| `Start-CM01-Display.vbs` | Launches `src/cm01_tray.ps1` hidden in the background without a console window. |
| `Start-CM01-Display-Console.cmd` | Launches `src/cm01_tray.ps1` with a visible console window for debugging. |
| `.github/workflows/ci.yml` | GitHub Actions workflow checking Python syntax (`src/stream_h264.py`) and JSON validity (`config.json`). |
| `.github/ISSUE_TEMPLATE/` | Bug report and feature request templates for GitHub Issues. |
| `LICENSE` | MIT License. |

---

## 한국어

TRYX Panorama 360 2025(`cm01`, Android 11) 수냉쿨러 화면을 USB ADB로 연결해서 Windows 확장 모니터(`2240x1080 @ 60Hz`)로 쓰는 프로그램입니다. APK 설치, 루팅, 펌웨어 수정 없이 동작합니다.

FFmpeg(`ddagrab`)로 Windows 화면을 캡처해 NVIDIA `h264_nvenc`(Baseline)로 인코딩한 뒤, ADB를 통해 쿨러 내부 `app_process`에서 도는 수신기(`OMX.rk.video_decoder.avc`)로 보내 `SurfaceControl` 오버레이에 띄우는 방식입니다. 일시정지하거나 종료하면 오버레이가 내려가고 원래 TRYX 기본 화면으로 바로 돌아옵니다.

테스트 환경: Windows 11, NVIDIA GPU (`h264_nvenc`), TRYX Panorama 360 2025 (`cm01`, Android 11).

### 빠른 시작 (권장)

1. **[Virtual Display Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver)**를 설치하고 Windows에 `2240x1080 @ 60Hz` 확장 디스플레이를 추가합니다. (`src/cm01_tray.ps1`이 `*Virtual Display Driver*` 이름의 모니터를 직접 찾아 캡처하므로 필수입니다.)
2. [Releases](https://github.com/regebbu1/cm01-display/releases/tag/v1.0.0)에서 **`cm01-display-v1.0.0-win64.zip`** 파일 하나만 받아 압축을 풉니다. (`bin/cm01_h264.jar`가 이미 들어 있습니다.)
3. **`setup.bat`**을 더블클릭합니다. `winget`으로 Python, FFmpeg, ADB 설치를 자동으로 확인/설치하고 `bin/cm01_h264.jar`와 `adb devices` 연결 상태까지 체크합니다.
4. **`Start-CM01-Display.vbs`**를 더블클릭하면 시스템 트레이로 바로 실행됩니다. (로그를 보려면 `Start-CM01-Display-Console.cmd` 실행)

### 참고

- 캡처, 인코딩, USB ADB 전송, 디코딩을 거치기 때문에 **약 0.2초 정도 지연**이 있습니다. 모니터링이나 채팅창, 영상 같은 보조 모니터 용도로는 괜찮지만 반응속도가 중요한 게임 주 화면용으로는 맞지 않습니다.
- `cm01` 펌웨어가 일반 쉘(`uid=2000`)에서 APK 설치를 막고 있어 `app_process` + `SurfaceControl` 방식을 사용합니다. 시스템 파티션을 건드리지 않으므로 종료하거나 재부팅하면 바로 원래 상태로 돌아옵니다.
- Virtual Display Driver 설치 후 `2240x1080 @ 60Hz`가 기본 목록에 없으면 `vdd_settings.xml`에 직접 추가해야 합니다.
- 60fps 상시 구동 시 NVENC 세션 1개를 계속 사용하고 GPU 유휴 전력이 조금 올라갈 수 있습니다. (트레이 메뉴에서 `30 fps`로 낮추면 완화됩니다.)
- `product:cm01` (Rockchip `rk356x`, Android 11, `armeabi-v7a`)에서만 확인했습니다. Panorama SE(`cm01_se`)는 미검증이며 현재 필터에서 자동으로 잡히지 않습니다.
- `Start-CM01-Display.vbs`로 실행하면 창 없이 시스템 트레이에 상주합니다. 트레이 메뉴에서 ON/OFF, `30`/`60 fps`, `5M`/`8M`/`12M` 비트레이트 변경(`config.json` 자동 저장), Windows 시작 시 자동 실행 설정이 가능합니다.
- USB 재연결, 절전 복귀, 프로세스 종료 시 자동으로 다시 붙습니다.

### 수동 설치 및 소스 빌드 (선택)

- Windows 10/11, NVIDIA GPU (`h264_nvenc` 지원)
- [VirtualDrivers/Virtual-Display-Driver](https://github.com/VirtualDrivers/Virtual-Display-Driver) (`2240x1080 @ 60Hz`, 필수)
- Python 3.10+, FFmpeg (`ddagrab`, `h264_nvenc` 지원), ADB (`platform-tools`) `PATH` 등록
- `bin/cm01_h264.jar`를 직접 빌드할 경우 (JDK 및 Android SDK 필요):
  ```powershell
  powershell -ExecutionPolicy Bypass -File build_receiver.ps1
  ```

### 파일 구성

| 파일 | 설명 |
| --- | --- |
| `setup.bat` / `setup.ps1` | `winget`으로 Python, FFmpeg, ADB를 자동 설치하고 `bin/cm01_h264.jar` 누락 시 자동 다운로드하는 원클릭 설치 스크립트입니다. |
| `android/Cm01H264Receiver.java` | `cm01` 내부에서 `app_process`로 실행되는 H.264 수신기. `OMX.rk.video_decoder.avc`로 디코딩하고 `SurfaceControl` 오버레이에 출력합니다. |
| `build_receiver.ps1` | JDK와 Android SDK를 찾아 `Cm01H264Receiver.java`를 `bin/cm01_h264.jar`로 컴파일 및 DEX 변환합니다. |
| `src/stream_h264.py` | FFmpeg(`ddagrab`)로 Windows 화면을 캡처해 `h264_nvenc`로 인코딩한 뒤 ADB/TCP로 전송합니다. |
| `src/cm01_tray.ps1` | ON/OFF, FPS/비트레이트 전환, 자동 재연결, 시작프로그램 등록을 담당하는 Windows 트레이 앱입니다. |
| `config.json` | `fps`, `bitrate`, `bufsize`, `port`, `capture`, `adb_path`, `python_path` 기본 설정 파일입니다. |
| `Start-CM01-Display.vbs` | 콘솔 창 없이 `src/cm01_tray.ps1`을 백그라운드로 실행하는 런처입니다. |
| `Start-CM01-Display-Console.cmd` | 디버깅용으로 콘솔 창을 띄워 `src/cm01_tray.ps1`을 실행합니다. |
| `.github/workflows/ci.yml` | `src/stream_h264.py` 문법과 `config.json` 유효성을 검사하는 GitHub Actions CI입니다. |
| `.github/ISSUE_TEMPLATE/` | 버그 리포트 및 기능 요청 이슈 템플릿입니다. |
| `LICENSE` | MIT 라이선스 파일입니다. |

## License

[MIT](LICENSE)
