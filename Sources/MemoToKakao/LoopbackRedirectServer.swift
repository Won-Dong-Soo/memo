import Foundation
import Network

final class LoopbackRedirectServer {
    enum ServerError: LocalizedError {
        case invalidPort
        case unavailable(String)
        case timedOut
        case cancelled
        case badRequest(String)

        var errorDescription: String? {
            switch self {
            case .invalidPort:
                return "리다이렉트 URI의 포트가 올바르지 않습니다."
            case .unavailable(let detail):
                return "로컬 콜백 서버를 시작할 수 없습니다: \(detail)"
            case .timedOut:
                return "로그인 대기 시간이 초과되었습니다. 다시 시도하세요."
            case .cancelled:
                return "로그인이 취소되었습니다."
            case .badRequest(let detail):
                return "로그인 응답을 해석할 수 없습니다: \(detail)"
            }
        }
    }

    private let port: NWEndpoint.Port
    private let path: String
    private let expectedState: String?

    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var listener: NWListener?
    private var finished = false
    private let queue = DispatchQueue(label: "com.wondongsoo.memotokakao.loopback")

    init(port: UInt16, path: String, expectedState: String?) throws {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw ServerError.invalidPort
        }
        self.port = endpointPort
        self.path = path.isEmpty ? "/" : path
        self.expectedState = expectedState
    }

    func start(timeout: TimeInterval = 240) async throws -> String {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()

            do {
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                let listener = try NWListener(using: parameters, on: port)
                listener.newConnectionHandler = { [weak self] connection in
                    self?.handle(connection)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed(let error) = state {
                        self?.finish(.failure(ServerError.unavailable(error.localizedDescription)))
                    }
                }
                self.listener = listener
                listener.start(queue: queue)
            } catch {
                finish(.failure(ServerError.unavailable(error.localizedDescription)))
                return
            }

            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(ServerError.timedOut))
            }
        }
    }

    func cancel() {
        finish(.failure(ServerError.cancelled))
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data,
                  let request = String(data: data, encoding: .utf8),
                  let firstLine = request.components(separatedBy: "\r\n").first,
                  let target = firstLine.split(separator: " ").dropFirst().first,
                  let components = URLComponents(string: "http://127.0.0.1\(target)") else {
                self.respond(connection, html: Self.errorPage("잘못된 요청입니다."))
                self.finish(.failure(ServerError.badRequest("요청 형식 오류")))
                return
            }

            if let errorCode = components.queryItems?.first(where: { $0.name == "error" })?.value {
                self.respond(connection, html: Self.errorPage("카카오 로그인이 취소되었습니다. (code: \(errorCode))"))
                self.finish(.failure(ServerError.cancelled))
                return
            }

            let receivedPath = components.path.isEmpty ? "/" : components.path
            guard receivedPath == self.path else {
                self.respond(connection, html: Self.errorPage("등록된 콜백 경로가 아닙니다."))
                self.finish(.failure(ServerError.badRequest("경로 불일치")))
                return
            }

            if let expectedState = self.expectedState {
                let receivedState = components.queryItems?.first(where: { $0.name == "state" })?.value
                guard receivedState == expectedState else {
                    self.respond(connection, html: Self.errorPage("state 값이 일치하지 않습니다."))
                    self.finish(.failure(ServerError.badRequest("state 불일치")))
                    return
                }
            }

            guard let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
                self.respond(connection, html: Self.errorPage("인가 코드를 받지 못했습니다."))
                self.finish(.failure(ServerError.badRequest("code 없음")))
                return
            }

            self.respond(connection, html: Self.successPage)
            self.finish(.success(code))
        }
    }

    private func respond(_ connection: NWConnection, html: String) {
        let body = Data(html.utf8)
        let headers = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(headers.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(_ result: Result<String, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let pending = continuation
        continuation = nil
        let listener = self.listener
        self.listener = nil
        lock.unlock()

        listener?.cancel()
        switch result {
        case .success(let code):
            pending?.resume(returning: code)
        case .failure(let error):
            pending?.resume(throwing: error)
        }
    }

    private static let successPage = """
    <!doctype html><html lang="ko"><head><meta charset="utf-8"><title>로그인 완료</title></head>
    <body style="font-family:-apple-system,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;background:#f6f6f8">
    <div style="text-align:center"><h2>로그인 완료 ✅</h2><p>이 창을 닫고 MemoToKakao 설정 창으로 돌아가세요.</p></div></body></html>
    """

    private static func errorPage(_ message: String) -> String {
        """
        <!doctype html><html lang="ko"><head><meta charset="utf-8"><title>로그인 실패</title></head>
        <body style="font-family:-apple-system,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;background:#f6f6f8">
        <div style="text-align:center"><h2>로그인 실패</h2><p>\(message)</p></div></body></html>
        """
    }
}
