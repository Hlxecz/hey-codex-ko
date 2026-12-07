<div align="center">

# Hey Codex 한국어판

**“Hey Codex”라고 부르면 Mac에서 ChatGPT 음성 모드가 열립니다.**

[![License](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square)](LICENSE)

[원본 프로젝트](https://github.com/cyburke/hey-codex) · [원본 영문 README](README.en.md) · [문제 신고](https://github.com/Hlxecz/hey-codex-ko/issues)

</div>

Hey Codex는 메뉴 막대에서 영어 호출어를 감지하고, ChatGPT 데스크톱 앱의 음성 모드 단축키를 대신 누르는 도구입니다. 이 저장소는 [cyburke/hey-codex](https://github.com/cyburke/hey-codex)의 한국어 UI 포크입니다.

## 한국어판 변경 사항

- 메뉴, 초기 설정, 마이크·권한 안내, 호출어 등록 화면을 한국어로 번역했습니다.
- 오류 메시지와 마이크 접근 요청 문구를 한국어로 바꿨습니다.
- 최신 Swift 빌드 방식에서도 C++ 헤더를 찾도록 SwiftPM 경로 설정을 고쳤습니다.
- 기본 호출어는 영어 **“Hey Codex”**입니다. 한국어 UI가 한국어 호출어 모델을 뜻하지는 않습니다.

## 필요한 환경

- macOS 14.4 이상
- Swift 6 이상과 Xcode 또는 Command Line Tools
- **음성 기능을 사용할 수 있는 ChatGPT 데스크톱 앱과 계정**
- 마이크 접근 및 앱 제어 권한

ChatGPT에서 음성 모드가 먼저 동작해야 합니다. Hey Codex는 ChatGPT에 없는 음성 기능을 추가하지 않습니다.

## 빌드 및 실행

```bash
git clone https://github.com/Hlxecz/hey-codex-ko.git
cd hey-codex-ko
./scripts/fetch-sherpa.sh
./scripts/fetch-models.sh
swift test
swift run hey-codex-selftest all
./scripts/build-release.sh
open dist/HeyCodex.app
```

빌드 결과는 `dist/HeyCodex.app`입니다. 음성 감지 라이브러리와 모델은 스크립트가 원본 배포처에서 내려받습니다. 선택 사항인 대용량 ASR 모델은 일반 실행에 필요하지 않습니다.

원본 README의 Homebrew 명령은 **원본 영어판**을 설치합니다. 한국어판은 이 저장소의 소스를 빌드하세요.

## 처음 설정하기

1. Hey Codex의 초기 설정에서 **마이크** 접근을 허용합니다.
2. **앱 제어 권한**을 허용합니다. 시스템 설정 → 개인정보 보호 및 보안의 **기기 제어 및 데이터 접근**, 또는 macOS 버전에 따라 **손쉬운 사용**에서 HeyCodex를 켭니다.
3. ChatGPT의 설정 → 음성에서 **음성 대화 단축키**를 지정합니다. Hey Codex의 초기값은 **Control + Option + V (`⌃⌥V`)**이며, 양쪽 설정이 같아야 합니다. ChatGPT에 이 키가 기본 등록되어 있다고 가정하지 마세요.
4. **저장하고 테스트**를 눌러 ChatGPT 음성 창이 실제로 열리는지 확인합니다.
5. 음성 대화를 닫은 뒤 **“Hey Codex”**라고 불러 봅니다.

메뉴 막대 아이콘에서 **설정**, **초기 설정 및 진단**, **로그인 시 실행**을 변경할 수 있습니다. 설정이 끝나면 기본적으로 로그인 시 실행됩니다.

## 나만의 호출어 등록

메뉴에서 **나만의 호출어 설정**을 선택하고 영어 문구를 입력한 뒤, 안내에 따라 같은 문구를 세 번 말합니다. 예를 들어 `Hey Co`를 입력했다면 평소 목소리로 “헤이 코”라고 말하면 됩니다.

- 등록창에 **저장했습니다. 호출어 감지 중입니다**가 표시되어야 적용된 것입니다. 실패하거나 취소하면 이전 호출어가 유지됩니다.
- 짧은 문구나 발음은 사람·마이크에 따라 인식률이 달라집니다. 녹음에서 통과해도 실제 호출을 별도로 확인하세요.
- 등록하는 동안 일반 호출어 감지는 잠시 중단됩니다.
- 이 기능은 호출어를 조정하며, 말한 사람이 본인인지 확인하는 음성 인증 기능은 아닙니다.

## 마이크와 개인정보

호출을 언제든 감지하려면 Hey Codex가 실행 중인 동안 마이크를 사용해야 합니다. 메뉴 막대·노치 근처의 마이크 사용 표시는 정상입니다. 감지를 멈추려면 **Hey Codex 종료**를 선택하세요. ChatGPT의 단축키는 계속 사용할 수 있습니다.

호출어 감지는 Mac 안에서 처리하며, 기본적으로 사용자의 음성을 파일로 저장하거나 외부로 전송하지 않습니다. 등록에 사용한 음성은 처리 후 버립니다. 개발용 진단 저장을 별도로 켠 경우는 예외입니다. **ChatGPT 음성 대화가 시작된 이후의 음성 처리는 ChatGPT의 설정과 정책을 따릅니다.**

앱은 하루 한 번 원본 프로젝트의 GitHub 릴리스를 확인할 수 있습니다. **자동으로 업데이트 확인**을 끄면 이 요청도 하지 않습니다. 현재 업데이트 확인 대상은 원본이며, 업데이트를 자동으로 설치하지 않습니다.

사용자 설정과 개인 호출어는 `~/Library/Application Support/HeyCodex`에 저장되며, 이 Git 저장소에 포함되지 않습니다.

## 알려진 제한과 문제 해결

- Apple 공증을 받지 않은 로컬 빌드입니다. 첫 실행 시 macOS의 실행 허용 절차가 필요할 수 있습니다.
- 기본 로컬 빌드는 임시 서명을 사용하므로 다시 빌드한 앱에서는 권한을 재허용해야 할 수 있습니다. 설정의 스위치가 켜져 있어도 적용되지 않으면 기존 HeyCodex 항목을 제거하고 다시 허용하세요.
- **단축키부터 확인하세요.** 키보드로 ChatGPT 음성 모드가 열리지 않으면 호출어로도 열 수 없습니다.
- **호출어 등록·설정 변경 뒤 반응이 없으면 Hey Codex를 종료하고 다시 실행하세요.** 로컬 사용 중 감지 대기가 재개되지 않는 증상이 있었고, 재실행 후 `Hey Co` 호출이 동작하는 것을 확인했습니다.
- 음성 대화가 이미 열려 있는 동안에는 호출어로 같은 대화를 다시 열지 않도록 동작합니다. 대화를 닫은 뒤 테스트하세요.
- 설정 → 마이크에서 실제 사용 중인 입력 기기를 확인하고, 필요하면 감지 민감도를 조절하세요.
- 오인식이나 감지 실패는 발생할 수 있으며, 모든 음성·마이크에서 같은 인식률을 보장하지 않습니다.

문제는 [이 저장소의 Issues](https://github.com/Hlxecz/hey-codex-ko/issues)에 남겨 주세요. 공개를 원하지 않는 녹음·대화 내용·인증 정보는 첨부하지 마세요.

## 검증

한국어판 작업 중 단위 테스트 126개, `hey-codex-selftest all`, 릴리스 빌드 및 번들 모델 검사를 통과했습니다. 실제 Mac에서 사용자 호출어 `Hey Co`를 등록하고 ChatGPT 음성 창이 열리는 것도 확인했습니다. 이는 해당 환경에서의 결과이며, 다른 환경에서는 다시 확인해야 합니다.

자세한 개발 지침과 검증 절차는 [CONTRIBUTING.md](CONTRIBUTING.md), [TESTING.md](TESTING.md)를 참고하세요.

## 출처와 라이선스

- 한국어판: [Hlxecz/hey-codex-ko](https://github.com/Hlxecz/hey-codex-ko)
- 직접 원본: [cyburke/hey-codex](https://github.com/cyburke/hey-codex)
- 최초 기반 프로젝트: [littlemelon77/hey-claude](https://github.com/littlemelon77/hey-claude)
- 음성 감지: [k2-fsa/sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx)

원본 저작권 고지와 **GPL-3.0** 라이선스를 유지합니다. 전체 라이선스는 [LICENSE](LICENSE), 타사 고지는 [NOTICE](NOTICE)에 있습니다. 한국어판의 변경 파일은 이 저장소의 커밋 이력에서 확인할 수 있습니다.

OpenAI의 공식 제품이 아니며, OpenAI와 제휴하거나 승인을 받은 프로젝트가 아닙니다. ChatGPT는 연결 대상 앱을 설명하기 위해 사용한 상표입니다.
