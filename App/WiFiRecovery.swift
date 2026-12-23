import Foundation
import CoreFoundation
import Darwin

/// 通过私有 MobileWiFi 框架请求断开当前 Wi-Fi，让 iOS 自动重新关联。
/// 用于 iOS 16 上热点 DHCP 地址变化后 CarPlay 服务卡住、关开 Wi-Fi 才恢复的情况。
/// 所有符号都动态查找；系统不提供或权限不足时只返回失败描述，不影响其他功能。
enum WiFiRecovery {
    private typealias ManagerCreate = @convention(c) (CFAllocator?, Int32) -> OpaquePointer?
    private typealias ManagerGetDevice = @convention(c) (OpaquePointer?) -> OpaquePointer?
    private typealias DeviceDisassociate = @convention(c) (OpaquePointer?) -> Int32

    private struct API {
        let create: ManagerCreate
        let getDevice: ManagerGetDevice
        let disassociate: DeviceDisassociate
    }
    private static var loaded = false
    private static var api: API?
    private static var manager: OpaquePointer?
    private static var device: OpaquePointer?

    private static func loadAPI() -> API? {
        if loaded { return api }
        loaded = true
        let handle = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW)
        guard let handle,
              let create = dlsym(handle, "WiFiManagerClientCreate"),
              let getDevice = dlsym(handle, "WiFiManagerClientGetDevice"),
              let disassociate = dlsym(handle, "WiFiDeviceClientDisassociate") else { return nil }
        api = API(create: unsafeBitCast(create, to: ManagerCreate.self),
                  getDevice: unsafeBitCast(getDevice, to: ManagerGetDevice.self),
                  disassociate: unsafeBitCast(disassociate, to: DeviceDisassociate.self))
        return api
    }

    /// Returns a short log description; `nil` means the request was accepted.
    @discardableResult
    static func reconnect() -> String {
        guard let api = loadAPI() else { return "MobileWiFi 不可用" }
        if manager == nil { manager = api.create(kCFAllocatorDefault, 0) }
        guard let manager else { return "无法创建 WiFiManagerClient（可能缺少 wifi.manager-access 权限）" }
        if device == nil { device = api.getDevice(manager) }
        guard let device else { return "无法获取 Wi-Fi 设备" }
        let result = api.disassociate(device)
        return result == 0 ? "已请求断开 Wi-Fi，等待系统自动重连" : "断开 Wi-Fi 返回错误 \(result)"
    }
}
