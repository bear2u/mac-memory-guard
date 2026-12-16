export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export SDKROOT="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
export PATH="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin:$PATH"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
export SWIFT_MODULECACHE_PATH="$PWD/.build/cache"
mkdir -p .build
