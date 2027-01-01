import Foundation
import Darwin

/// 锁屏门禁用的系统账户密码校验（对齐 UU 远程「只验证身份、不解锁屏幕」）。
///
/// 走系统自带的 OpenPAM（`/usr/lib/libpam.2.dylib`，dlopen + dlsym 调用，不新增链接依赖），
/// service 用 `login`（`/etc/pam.d/login` 里是 `pam_opendirectory`，本地账户可用）。
/// 只做 `pam_authenticate`，不触碰屏保/锁屏状态。
enum RemoteTerminalAuth {

    // 注意：@convention(c) 的函数类型里不能用 Swift 结构体指针（不可在 ObjC 表示），
    // 参数统一用 UnsafeRawPointer，回调内部再 assumingMemoryBound 成 PAM 结构体。
    private typealias PamConvFn = @convention(c) (
        Int32,
        UnsafeRawPointer?,
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?
    ) -> Int32
    private typealias PamStartFn = @convention(c) (
        UnsafePointer<CChar>?,
        UnsafePointer<CChar>?,
        UnsafeRawPointer?,
        UnsafeMutablePointer<UnsafeMutableRawPointer?>?
    ) -> Int32
    private typealias PamAuthenticateFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    private typealias PamEndFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32

    private struct PamMessage {
        var msg_style: Int32
        var msg: UnsafePointer<CChar>?
    }

    private struct PamResponse {
        var resp: UnsafeMutablePointer<CChar>?
        var resp_retcode: Int32
    }

    private struct PamConv {
        var conv: PamConvFn?
        var appdata_ptr: UnsafeMutableRawPointer?
    }

    private static let PAM_SUCCESS: Int32 = 0
    private static let PAM_PROMPT_ECHO_OFF: Int32 = 1
    private static let PAM_PROMPT_ECHO_ON: Int32 = 2
    private static let PAM_CONV_ERR: Int32 = 19

    private static let lock = NSLock()
    private static var loaded = false
    private static var handle: UnsafeMutableRawPointer?
    private static var pamStart: PamStartFn?
    private static var pamAuthenticate: PamAuthenticateFn?
    private static var pamEnd: PamEndFn?

    private static func loadIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if loaded { return handle != nil }
        loaded = true
        let candidates = [
            "/usr/lib/libpam.2.dylib",
            "/usr/lib/libpam.dylib",
        ]
        for path in candidates {
            if let h = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                guard let s = dlsym(h, "pam_start"),
                      let a = dlsym(h, "pam_authenticate"),
                      let e = dlsym(h, "pam_end") else {
                    dlclose(h)
                    continue
                }
                handle = h
                pamStart = unsafeBitCast(s, to: PamStartFn.self)
                pamAuthenticate = unsafeBitCast(a, to: PamAuthenticateFn.self)
                pamEnd = unsafeBitCast(e, to: PamEndFn.self)
                return true
            }
        }
        return false
    }

    /// 校验当前登录用户（`NSUserName()`）的系统账户密码。返回 true 表示密码正确。
    static func verify(password: String) -> Bool {
        guard !password.isEmpty else { return false }
        guard loadIfNeeded(), let pamStart, let pamAuthenticate, let pamEnd else { return false }
        let user = NSUserName()
        let passwordBytes = Array(password.utf8CString) // 含结尾 \0
        return passwordBytes.withUnsafeBufferPointer { pwBuf -> Bool in
            let pwPtr = UnsafeMutableRawPointer(mutating: pwBuf.baseAddress!)
            // ⚠️ @convention(c) 闭包不能捕获任何上下文（连静态属性也不行），常量用字面量。
            let callback: PamConvFn = { numMsg, msgRaw, respRaw, appdata in
                // PAM_SUCCESS = 0, PAM_CONV_ERR = 19; PAM_PROMPT_ECHO_OFF = 1, PAM_PROMPT_ECHO_ON = 2
                guard numMsg > 0, let msgRaw, let respRaw, let appdata else { return 19 }
                let count = Int(numMsg)
                let msgs = msgRaw.assumingMemoryBound(to: UnsafeMutablePointer<PamMessage>?.self)
                guard let raw = calloc(count, MemoryLayout<PamResponse>.stride) else { return 19 }
                let responses = raw.bindMemory(to: PamResponse.self, capacity: count)
                for i in 0..<count {
                    let style = msgs[i]?.pointee.msg_style ?? 0
                    if style == 1 || style == 2 {
                        responses[i].resp = strdup(appdata.assumingMemoryBound(to: CChar.self))
                        responses[i].resp_retcode = 0
                    } else {
                        responses[i].resp = nil
                        responses[i].resp_retcode = 0
                    }
                }
                respRaw.assumingMemoryBound(to: UnsafeMutablePointer<PamResponse>?.self).pointee = responses
                return 0
            }
            var conv = PamConv(conv: callback, appdata_ptr: pwPtr)

            var pamh: UnsafeMutableRawPointer?
            let startRC = withUnsafePointer(to: &conv) { convPtr in
                pamStart("login", user, convPtr, &pamh)
            }
            guard startRC == PAM_SUCCESS, let pamh else { return false }
            let authRC = pamAuthenticate(pamh, 0)
            _ = pamEnd(pamh, authRC)
            return authRC == PAM_SUCCESS
        }
    }
}
