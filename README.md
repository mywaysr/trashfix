<img src="docs/icon.png" width="128" alt="말끔 앱 아이콘">

# 말끔 (TrashFix)

휴지통에서 완전 삭제가 안 되는 항목의 원인을 찾아 지우는 macOS 앱입니다.

| 목록 | 결과 |
|---|---|
| ![휴지통 목록과 예상 원인](docs/list.png) | ![삭제 결과와 사용한 방법](docs/result.png) |

## 어떤 문제를 푸나

exFAT 외장 디스크에서 폴더가 비어 보이는데도 "사용 중"이라며 지워지지 않는 경우가 있습니다. macOS 26.6의 exFAT 디스크에서 다음을 재현했습니다.

1. 한글 이름이 완성형(NFC)으로 저장된 파일이 목록에는 자모 분리형(NFD)으로 나온다.
2. 목록에 나온 이름으로 지우면 `ENOENT`(없는 파일)로 거부된다.
3. 숨은 `._파일이름`이 남아, 비어 보이는 폴더의 삭제가 `ENOTEMPTY`로 실패한다.

말끔은 저장된 이름 형식을 찾아 지우고, 안 되면 영문 임시 이름으로 바꾼 뒤 지웁니다. 다음도 처리합니다.

- 파일 잠금, 삭제 거부 설정(ACL), 폴더 쓰기 권한 문제
- 사용 중인 파일: 다시 시도한 뒤 사용 중인 프로그램 표시
- 다른 사용자가 소유한 파일: macOS 암호 창을 거쳐 관리자 권한으로 삭제 (실제 암호 창을 거친 시험은 아직 하지 않음)

SIP 보호 파일과 읽기 전용 디스크의 파일은 지울 수 없으며 이유를 안내합니다.

> **완전 삭제는 되돌릴 수 없습니다.** 확인 창의 항목과 파일 수를 보고 진행하세요.

## 빌드

macOS 14 이상과 Xcode가 필요합니다. 만들고 시험한 환경은 Apple Silicon, macOS 26.6, Xcode 27.3입니다.

```bash
xcodebuild -project TrashFix.xcodeproj -scheme TrashFix -configuration Release -derivedDataPath build build
open build/Build/Products/Release
```

기본은 인증서 없이 내 맥에서 실행하는 서명입니다. 이 방식은 다시 빌드할 때마다 전체 디스크 접근 권한을 새로 켜야 할 수 있습니다. 내 인증서로 서명하려면 `Config/Local.xcconfig`를 만듭니다.

```
DEVELOPMENT_TEAM = 내 팀 ID
CODE_SIGN_IDENTITY = Apple Development
```

프로젝트 설정은 `project.yml`에 있습니다. 바꾼 뒤에는 [XcodeGen](https://github.com/yonaskolb/XcodeGen)으로 `xcodegen generate`를 실행합니다.

## 사용

1. 앱을 응용 프로그램 폴더로 옮기고 엽니다.
2. 시스템 설정 → 개인정보 보호 및 보안 → **전체 디스크 접근 권한**에서 말끔을 켜고 앱을 다시 엽니다.
3. 지울 항목을 고르고 **완전 삭제**를 누릅니다.

## 테스트

```bash
cd Packages/TrashFixCore
swift test
# exFAT 시험까지 실행하려면 exFAT 디스크 안의 빈 폴더를 지정합니다
TRASHFIX_EXFAT=/Volumes/디스크/시험폴더 swift test
```

## 라이선스

[MIT](LICENSE). 누구나 쓰고, 고치고, 배포할 수 있습니다. 보증은 없습니다.
