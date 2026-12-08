# SplitBar 1.0.1 공개 준비

## 저장소와 릴리스

1. `Package.swift`, `Sources/`, `Resources/`, `Scripts/`, `Tests/`와 문서를 저장소에 올립니다. `.gitignore`는 빌드 캐시와 배포 디렉터리를 제외합니다.
2. 배포용 Mac에서 `./Scripts/release.sh`를 실행한 뒤 `v1.0.1` 릴리스에 `dist/SplitBar-1.0.1.dmg`와 `dist/appcast.xml`을 함께 첨부하고 최신 릴리스로 지정합니다. [GitHub 릴리스 관리](https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository)
3. 현재 빌드 스크립트는 로컬용 ad-hoc 서명을 적용합니다. 공개용 설치 파일에는 Developer ID 서명과 Apple 공증을 준비합니다. [Apple 공증 안내](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
4. 소스의 수정·재배포를 허용하려면 권리자가 공개할 라이선스를 선택합니다. 현재 소스에 별도 오픈소스 라이선스가 지정되어 있지 않습니다. [GitHub 저장소 라이선스 안내](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/licensing-a-repository)

## 소스와 리소스

- 배치 로직은 프로젝트의 Swift 코드와 macOS Accessibility 및 Core Graphics API를 사용합니다. 업데이트 확인과 설치에는 Sparkle을 사용합니다. 라이선스는 앱의 리소스에 포함됩니다.
- 앱 아이콘의 원본은 `Resources/AppIcon.png`에 있습니다. 메뉴 막대 아이콘과 배치 도형은 프로젝트 내 코드로 그리며 일반 동작의 아이콘에는 macOS 시스템 심볼을 사용합니다.
- Magnet의 이름과 번들 ID는 두 앱이 동시에 실행되는지 감지하는 데 사용합니다. 공개 대상 파일에서 Magnet 실행 파일, 프레임워크, 번들 리소스를 불러오는 경로는 확인되지 않았습니다.
- 기능과 검증 범위는 [기능 목록](FEATURES.md)과 [검증 결과](TESTING.md)에 기록합니다.

## 업데이트와 손쉬운 사용 승인

macOS는 이전에 승인한 앱의 코드 서명 요건을 새 버전에도 적용합니다. 빌드 45까지의 임시 서명은 빌드별 해시를 사용했습니다. 빌드 46은 인증서와 번들 ID를 사용하므로 기존 승인에서 전환할 때 한 번 다시 승인해야 합니다. [Apple 코드 서명 요건](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

빌드 46을 만든 Mac의 로그인 키체인에는 **SplitBar Release Code Signing** 인증서와 개인 키가 있습니다. 빌드 스크립트는 `~/Library/Application Support/SplitBar Signing/identity.sha1`을 읽어 해당 인증서를 사용합니다. 다음 빌드에도 같은 인증서와 개인 키를 사용하면 같은 코드 서명 요건을 유지합니다. 인증서를 다른 Mac에서 사용하려면 키체인 접근에서 암호로 보호한 백업을 내보낸 뒤 가져오고, 빌드에 같은 인증서 지문을 지정합니다.

- 빌드 46과 별도로 서명한 시험용 빌드에서 서로의 코드 서명 요건을 만족하는 것을 확인했습니다. 손쉬운 사용을 승인한 뒤 실제 업데이트로 승인 유지까지 확인하는 검증은 별도로 필요합니다.
- 이 인증서는 자체 서명입니다. Apple이 발급한 Developer ID와 공증은 공개 다운로드 시 macOS의 배포 확인을 위한 별도 절차입니다. [Apple의 macOS 배포 서명 안내](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)
