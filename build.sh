#!/bin/bash
set -euo pipefail
# Build K2ge3Air.dylib for arm64 (requires Xcode clang + iPhoneOS SDK)
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
clang -fobjc-arc -target arm64-apple-ios15.0 -isysroot "$SDK" -dynamiclib \
  -framework Foundation -framework UIKit -framework ImageIO -framework CoreText -framework CoreGraphics -framework CoreData -framework UserNotifications \
  -install_name "@executable_path/Frameworks/K2ge3Air.dylib" \
  -o K2ge3Air.dylib Sources/K2ge3Air.m
file K2ge3Air.dylib
ls -lh K2ge3Air.dylib
clang -fobjc-arc -target arm64-apple-ios15.0 -isysroot "$SDK" -dynamiclib \
  -framework Foundation -framework UIKit -framework AVFoundation \
  -install_name "@executable_path/Frameworks/SiriVocabularyStub.dylib" \
  -o SiriVocabularyStub.dylib Sources/SiriVocabularyStub.m
file SiriVocabularyStub.dylib
ls -lh SiriVocabularyStub.dylib
