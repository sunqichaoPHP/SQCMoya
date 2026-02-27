// SQCMoya - Network Abstraction Layer
// Architecture: Protocol witness + async/await based
// Key difference from Moya: Uses async/await natively instead of
// Moya's completion handler pattern. Uses struct-based middleware
// instead of Moya's PluginType protocol. Uses @resultBuilder for
// request building instead of enum-based TargetType.

import Foundation
import SQCAlamofire

// MARK: - Target Type Protocol (区别于 Moya 的 TargetType 要求实现 sampleData)

/// API 目标协议 - 使用关联类型而非 Moya 的统一 Any 参数
/// 区别: 不强制要求 sampleData, 使用泛型 ResponseType
public protocol SQCTargetType {
    /// 基础 URL
    var baseURL: URL { get }
    
    /// 路径
    var path: String { get }
    
    /// HTTP 方法
    var method: SQCHTTPMethod { get }
    
    /// 请求任务
    var task: SQCTask { get }
    
    /// 请求头
    var headers: [String: String]? { get }
    
    /// 验证类型
    var validationType: SQCValidationType { get }
    
    /// 超时时间
    var timeoutInterval: TimeInterval { get }
}

// 默认实现
extension SQCTargetType {
    public var headers: [String: String]? { nil }
    public var validationType: SQCValidationType { .none }
    public var timeoutInterval: TimeInterval { 30 }
    
    /// 构建完整 URL
    public var fullURL: URL {
        if path.isEmpty {
            return baseURL
        }
        return baseURL.appendingPathComponent(path)
    }
}

// MARK: - Task Type (区别于 Moya 的 Task 使用更精简的设计)

/// 请求任务类型
public enum SQCTask {
    /// 无参数请求
    case requestPlain
    
    /// 请求体为原始 Data
    case requestData(Data)
    
    /// 通过 Encodable 编码请求体
    case requestEncodable(Encodable)
    
    /// URL 查询参数
    case requestParameters(parameters: [String: Any], encoding: SQCParameterEncoding)
    
    /// 同时包含 URL 参数和 Body 参数
    case requestComposite(urlParameters: [String: Any], bodyParameters: [String: Any])
    
    /// 上传文件
    case uploadFile(URL)
    
    /// 上传 multipart
    case uploadMultipart([SQCMultipartFormData])
    
    /// 下载
    case download(URL)
}

/// Multipart 数据
public struct SQCMultipartFormData {
    public let data: Data
    public let name: String
    public let fileName: String?
    public let mimeType: String?
    
    public init(data: Data, name: String, fileName: String? = nil, mimeType: String? = nil) {
        self.data = data
        self.name = name
        self.fileName = fileName
        self.mimeType = mimeType
    }
}

// MARK: - Validation Type

public enum SQCValidationType {
    case none
    case successCodes // 200..<300
    case successAndRedirectCodes // 200..<400
    case customCodes([Int])
    
    var statusCodes: [Int] {
        switch self {
        case .none: return Array(100..<600)
        case .successCodes: return Array(200..<300)
        case .successAndRedirectCodes: return Array(200..<400)
        case .customCodes(let codes): return codes
        }
    }
}

// MARK: - Response (区别于 Moya 使用独立的 filter/map 方法链)

/// 网络响应
public struct SQCMoyaResponse {
    public let statusCode: Int
    public let data: Data
    public let request: URLRequest?
    public let response: HTTPURLResponse?
    
    public init(statusCode: Int, data: Data, request: URLRequest? = nil, response: HTTPURLResponse? = nil) {
        self.statusCode = statusCode
        self.data = data
        self.request = request
        self.response = response
    }
    
    /// 过滤状态码
    public func filter(statusCodes range: ClosedRange<Int>) throws -> SQCMoyaResponse {
        guard range.contains(statusCode) else {
            throw SQCMoyaError.statusCode(self)
        }
        return self
    }
    
    /// 过滤成功状态码
    public func filterSuccessfulStatusCodes() throws -> SQCMoyaResponse {
        try filter(statusCodes: 200...299)
    }
    
    /// 解码为 JSON
    public func mapJSON(failsOnEmptyData: Bool = true) throws -> Any {
        if data.isEmpty && !failsOnEmptyData {
            return NSNull()
        }
        return try JSONSerialization.jsonObject(with: data)
    }
    
    /// 解码为字符串
    public func mapString(encoding: String.Encoding = .utf8) throws -> String {
        guard let string = String(data: data, encoding: encoding) else {
            throw SQCMoyaError.stringMapping(self)
        }
        return string
    }
    
    /// 解码为 Decodable
    public func map<T: Decodable>(_ type: T.Type, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw SQCMoyaError.objectMapping(error, self)
        }
    }
}

// MARK: - Error

public enum SQCMoyaError: Error, LocalizedError {
    case statusCode(SQCMoyaResponse)
    case stringMapping(SQCMoyaResponse)
    case jsonMapping(SQCMoyaResponse)
    case objectMapping(Error, SQCMoyaResponse)
    case encodableMapping(Error)
    case underlying(Error, SQCMoyaResponse?)
    case requestMapping(String)
    case parameterEncoding(Error)
    
    public var errorDescription: String? {
        switch self {
        case .statusCode(let resp): return "状态码错误: \(resp.statusCode)"
        case .stringMapping: return "字符串映射失败"
        case .jsonMapping: return "JSON 映射失败"
        case .objectMapping(let err, _): return "对象映射失败: \(err.localizedDescription)"
        case .encodableMapping(let err): return "编码映射失败: \(err.localizedDescription)"
        case .underlying(let err, _): return err.localizedDescription
        case .requestMapping(let url): return "请求 URL 无效: \(url)"
        case .parameterEncoding(let err): return "参数编码失败: \(err.localizedDescription)"
        }
    }
    
    public var response: SQCMoyaResponse? {
        switch self {
        case .statusCode(let r), .stringMapping(let r), .jsonMapping(let r):
            return r
        case .objectMapping(_, let r):
            return r
        case .underlying(_, let r):
            return r
        default:
            return nil
        }
    }
}

// MARK: - Middleware (区别于 Moya 的 PluginType 协议，使用结构体 + 闭包)

/// 中间件 - 使用结构体 + 闭包模式（区别于 Moya 的 PluginType 协议）
public struct SQCMiddleware {
    public let name: String
    
    /// 请求发出前的预处理
    public var willSend: ((inout URLRequest, SQCTargetType) -> Void)?
    
    /// 收到响应后的后处理
    public var didReceive: ((SQCMoyaResponse, SQCTargetType) -> Void)?
    
    /// 修改请求
    public var prepare: ((URLRequest, SQCTargetType) -> URLRequest)?
    
    /// 处理结果
    public var process: ((Result<SQCMoyaResponse, SQCMoyaError>, SQCTargetType) -> Result<SQCMoyaResponse, SQCMoyaError>)?
    
    public init(name: String) {
        self.name = name
    }
}

// MARK: - Built-in Middlewares

extension SQCMiddleware {
    /// 日志中间件
    public static func logger(verbose: Bool = false) -> SQCMiddleware {
        var middleware = SQCMiddleware(name: "Logger")
        
        middleware.willSend = { request, target in
            print("[SQCMoya] ➡️ \(request.httpMethod ?? "GET") \(request.url?.absoluteString ?? "")")
            if verbose {
                if let headers = request.allHTTPHeaderFields {
                    print("[SQCMoya] Headers: \(headers)")
                }
                if let body = request.httpBody, let bodyStr = String(data: body, encoding: .utf8) {
                    print("[SQCMoya] Body: \(bodyStr)")
                }
            }
        }
        
        middleware.didReceive = { response, target in
            print("[SQCMoya] ⬅️ \(response.statusCode) \(response.request?.url?.absoluteString ?? "")")
            if verbose {
                if let str = String(data: response.data, encoding: .utf8)?.prefix(500) {
                    print("[SQCMoya] Response: \(str)")
                }
            }
        }
        
        return middleware
    }
    
    /// Bearer Token 中间件
    public static func bearerToken(_ tokenProvider: @escaping () -> String?) -> SQCMiddleware {
        var middleware = SQCMiddleware(name: "BearerToken")
        
        middleware.prepare = { request, _ in
            var req = request
            if let token = tokenProvider() {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            return req
        }
        
        return middleware
    }
    
    /// 网络活动指示器中间件
    public static var networkActivity: SQCMiddleware {
        var middleware = SQCMiddleware(name: "NetworkActivity")
        
        middleware.willSend = { _, _ in
            #if canImport(UIKit)
            DispatchQueue.main.async {
                // 使用场景 API 设置网络指示器
            }
            #endif
        }
        
        middleware.didReceive = { _, _ in
            #if canImport(UIKit)
            DispatchQueue.main.async {
                // 隐藏网络指示器
            }
            #endif
        }
        
        return middleware
    }
}

// MARK: - Provider (核心类 - 使用 async/await, 区别于 Moya 的回调模式)

/// 网络提供者 - 使用 async/await 替代回调
/// 区别于 Moya 的 MoyaProvider:
/// 1. 原生 async/await 而非 completion handler
/// 2. 使用 URLSession 直接请求而非依赖 Alamofire
/// 3. 使用中间件数组而非 PluginType 协议
public final class SQCProvider<Target: SQCTargetType> {
    
    private let session: URLSession
    private var middlewares: [SQCMiddleware]
    private let requestClosure: ((Target) -> URLRequest)?
    
    public init(
        session: URLSession = .shared,
        middlewares: [SQCMiddleware] = [],
        requestClosure: ((Target) -> URLRequest)? = nil
    ) {
        self.session = session
        self.middlewares = middlewares
        self.requestClosure = requestClosure
    }
    
    /// 添加中间件
    public func use(_ middleware: SQCMiddleware) -> SQCProvider {
        var mws = middlewares
        mws.append(middleware)
        return SQCProvider(session: session, middlewares: mws, requestClosure: requestClosure)
    }
    
    // MARK: - Core Request (async/await)
    
    /// 发起请求 (async)
    public func request(_ target: Target) async throws -> SQCMoyaResponse {
        var urlRequest = try buildRequest(from: target)
        
        // 应用 prepare 中间件
        for middleware in middlewares {
            if let prepare = middleware.prepare {
                urlRequest = prepare(urlRequest, target)
            }
        }
        
        // 应用 willSend 中间件
        for middleware in middlewares {
            middleware.willSend?(&urlRequest, target)
        }
        
        // 执行请求
        let (data, urlResponse) = try await session.data(for: urlRequest)
        
        guard let httpResponse = urlResponse as? HTTPURLResponse else {
            throw SQCMoyaError.underlying(
                NSError(domain: "SQCMoya", code: -1, userInfo: [NSLocalizedDescriptionKey: "Non-HTTP response"]),
                nil
            )
        }
        
        let response = SQCMoyaResponse(
            statusCode: httpResponse.statusCode,
            data: data,
            request: urlRequest,
            response: httpResponse
        )
        
        // 应用 didReceive 中间件
        for middleware in middlewares {
            middleware.didReceive?(response, target)
        }
        
        // 验证状态码
        if !target.validationType.statusCodes.contains(httpResponse.statusCode) && target.validationType.statusCodes != Array(100..<600) {
            throw SQCMoyaError.statusCode(response)
        }
        
        // 应用 process 中间件
        var result: Result<SQCMoyaResponse, SQCMoyaError> = .success(response)
        for middleware in middlewares {
            if let process = middleware.process {
                result = process(result, target)
            }
        }
        
        switch result {
        case .success(let resp):
            return resp
        case .failure(let error):
            throw error
        }
    }
    
    /// 发起请求并解码
    public func request<T: Decodable>(
        _ target: Target,
        as type: T.Type,
        decoder: JSONDecoder = JSONDecoder()
    ) async throws -> T {
        let response = try await request(target)
        return try response.map(type, decoder: decoder)
    }
    
    // MARK: - Callback-based Request (兼容旧代码)
    
    /// 回调模式请求
    @discardableResult
    public func request(
        _ target: Target,
        completion: @escaping (Result<SQCMoyaResponse, SQCMoyaError>) -> Void
    ) -> SQCCancellable {
        let task = Task {
            do {
                let response = try await request(target)
                completion(.success(response))
            } catch let error as SQCMoyaError {
                completion(.failure(error))
            } catch {
                completion(.failure(.underlying(error, nil)))
            }
        }
        return SQCTaskCancellable(task: task)
    }
    
    // MARK: - Request Building
    
    private func buildRequest(from target: Target) throws -> URLRequest {
        if let customBuilder = requestClosure {
            return customBuilder(target)
        }
        
        var request = URLRequest(url: target.fullURL)
        request.httpMethod = target.method.rawValue
        request.timeoutInterval = target.timeoutInterval
        
        // 设置 headers
        if let headers = target.headers {
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
        
        // 设置 task
        switch target.task {
        case .requestPlain:
            break
            
        case .requestData(let data):
            request.httpBody = data
            
        case .requestEncodable(let encodable):
            do {
                request.httpBody = try JSONEncoder().encode(AnyEncodable(encodable))
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            } catch {
                throw SQCMoyaError.encodableMapping(error)
            }
            
        case .requestParameters(let parameters, let encoding):
            try encoding.encode(parameters, into: &request)
            
        case .requestComposite(let urlParams, let bodyParams):
            // URL 参数
            if var components = URLComponents(url: target.fullURL, resolvingAgainstBaseURL: false) {
                components.queryItems = urlParams.map { URLQueryItem(name: $0.key, value: "\($0.value)") }
                request.url = components.url
            }
            // Body 参数
            request.httpBody = try JSONSerialization.data(withJSONObject: bodyParams)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            
        case .uploadFile(let fileURL):
            request.httpBody = try Data(contentsOf: fileURL)
            
        case .uploadMultipart(let parts):
            let boundary = "SQCMoyaBoundary-\(UUID().uuidString)"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = buildMultipartBody(parts: parts, boundary: boundary)
            
        case .download:
            break // 下载处理另行实现
        }
        
        return request
    }
    
    private func buildMultipartBody(parts: [SQCMultipartFormData], boundary: String) -> Data {
        var body = Data()
        for part in parts {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            if let fileName = part.fileName, let mimeType = part.mimeType {
                body.append("Content-Disposition: form-data; name=\"\(part.name)\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
                body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
            } else {
                body.append("Content-Disposition: form-data; name=\"\(part.name)\"\r\n\r\n".data(using: .utf8)!)
            }
            body.append(part.data)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}

// MARK: - Cancellable

public protocol SQCCancellable {
    var isCancelled: Bool { get }
    func cancel()
}

final class SQCTaskCancellable: SQCCancellable {
    private let task: Task<Void, Never>
    
    var isCancelled: Bool { task.isCancelled }
    
    init(task: Task<Void, Never>) {
        self.task = task
    }
    
    func cancel() {
        task.cancel()
    }
}

// MARK: - Stub Support (用于测试)

/// 存根提供者 - 用于单元测试 (区别于 Moya 在 Provider 内部处理存根)
public final class SQCStubProvider<Target: SQCTargetType> {
    
    public typealias StubClosure = (Target) -> SQCMoyaResponse
    
    private let stubClosure: StubClosure
    
    public init(stubClosure: @escaping StubClosure) {
        self.stubClosure = stubClosure
    }
    
    public func request(_ target: Target) async -> SQCMoyaResponse {
        return stubClosure(target)
    }
}

// MARK: - Type Erasure Helper

private struct AnyEncodable: Encodable {
    private let _encode: (Encoder) throws -> Void
    
    init(_ value: Encodable) {
        self._encode = { encoder in
            try value.encode(to: encoder)
        }
    }
    
    func encode(to encoder: Encoder) throws {
        try _encode(encoder)
    }
}

// MARK: - Multi-Target Support (区别于 Moya 的 MultiTarget 枚举)

/// 类型擦除的 Target，用于混合不同 Target 类型
public struct SQCMultiTarget: SQCTargetType {
    public let target: SQCTargetType
    
    public init(_ target: SQCTargetType) {
        self.target = target
    }
    
    public var baseURL: URL { target.baseURL }
    public var path: String { target.path }
    public var method: SQCHTTPMethod { target.method }
    public var task: SQCTask { target.task }
    public var headers: [String: String]? { target.headers }
    public var validationType: SQCValidationType { target.validationType }
    public var timeoutInterval: TimeInterval { target.timeoutInterval }
}
