import COSDI
import OSDIContracts

/// A function that a model calls through `$limit` to bound the change of an unknown.
///
/// The parameters are: initialize, the address of the "limited" result, the new value, the old
/// value and the arguments of the model. The function must be pure and safe to call from
/// several threads. Models of a shared image use the same functions.
public struct OSDILimitFunction: Sendable, Equatable {
    public let name: String
    /// The number of arguments after the new and the old value.
    public let argumentCount: Int
    /// The address as an integer, because the function lives as long as the process.
    private let address: UInt

    /// Creates a function without model arguments.
    public init(name: String, _ function: @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double) -> Double) throws(OSDIContractError) {
        try self.init(name: name, argumentCount: 0, unsafeAddress: unsafeBitCast(function, to: UnsafeRawPointer.self))
    }

    /// Creates a function with one model argument.
    public init(name: String, _ function: @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double, Double) -> Double) throws(OSDIContractError) {
        try self.init(name: name, argumentCount: 1, unsafeAddress: unsafeBitCast(function, to: UnsafeRawPointer.self))
    }

    /// Creates a function with two model arguments.
    public init(name: String, _ function: @convention(c) (Bool, UnsafeMutablePointer<Bool>, Double, Double, Double, Double) -> Double) throws(OSDIContractError) {
        try self.init(name: name, argumentCount: 2, unsafeAddress: unsafeBitCast(function, to: UnsafeRawPointer.self))
    }

    /// Creates a function with any number of model arguments from its address.
    ///
    /// - Precondition: `unsafeAddress` is the address of a C function that takes a `_Bool`, a
    ///   `_Bool *`, and `2 + argumentCount` values of type `double`, and returns `double`. It is
    ///   not variadic, and it stays valid for the lifetime of the process. The SDK cannot check this.
    public init(name: String, argumentCount: Int, unsafeAddress: UnsafeRawPointer) throws(OSDIContractError) {
        guard !name.isEmpty, !name.utf8.contains(0), argumentCount >= 0, UInt32(exactly: argumentCount) != nil else {
            throw .invalidParameterValue
        }
        self.name = name; self.argumentCount = argumentCount; address = UInt(bitPattern: unsafeAddress)
    }

    /// Returns the SPICE3F5 functions `pnjlim(vt, vcrit)`, `fetlim(vto)` and `limvds()`.
    public static func spice3() throws(OSDIError) -> [Self] {
        var count: UInt32 = 0
        guard let functions = cs_osdi_spice3_limit_functions(&count) else { throw .invalidRange }
        var result: [Self] = []
        for index in 0..<Int(count) {
            let function = functions[index]
            guard let address = function.address else { throw .invalidRange }
            let name = try OSDINativeText.copy(function.name, maximumBytes: 64)
            do { result.append(try Self(name: name, argumentCount: Int(function.argument_count), unsafeAddress: address)) }
            catch { throw .contract(error) }
        }
        return result
    }

    /// Calls `body` with native records that are valid only during the call.
    internal static func withNative<Result>(_ functions: [Self], _ body: (UnsafeBufferPointer<cs_osdi_limit_function>) -> Result) -> Result {
        var names: [CChar] = [], offsets: [Int] = []
        for function in functions {
            offsets.append(names.count)
            for byte in function.name.utf8 { names.append(CChar(bitPattern: byte)) }
            names.append(0)
        }
        return names.withUnsafeBufferPointer { names in
            var records: [cs_osdi_limit_function] = []; records.reserveCapacity(functions.count)
            for (index, function) in functions.enumerated() {
                records.append(cs_osdi_limit_function(
                    name: cs_osdi_string_view(data: names.baseAddress! + offsets[index], length: UInt64(function.name.utf8.count)),
                    argument_count: UInt32(function.argumentCount), address: UnsafeRawPointer(bitPattern: function.address)))
            }
            return records.withUnsafeBufferPointer(body)
        }
    }
}
