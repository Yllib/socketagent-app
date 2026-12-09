Compile-only copies of the Android XR system interfaces that Jetpack XR
classes implement. Android XR devices provide the real ones in
`/system_ext/framework/com.android.extensions.xr.jar`. Without these, R8
can't tell the system calls those methods and deletes them, and the app
crashes on launch with an AbstractMethodError.

The jar is never packaged. Rebuild it after changing a stub:

    cd android/app/xr-stubs && rm -rf out && javac --release 8 -d out $(find src -name '*.java') && jar cf ../libs/xr-extensions-stubs.jar -C out .

If a new Jetpack XR version crashes the same way, list the system
interfaces the APK implements with dexdump and add any new ones here.
