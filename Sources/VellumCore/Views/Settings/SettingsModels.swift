enum AIConnectionStatus: Equatable {
    case idle
    case working(String)
    case success(String)
    case failure(String)

    var result: ToastMessage? {
        switch self {
        case .idle, .working: nil
        case .success(let message): ToastMessage(message, kind: .success)
        case .failure(let message): ToastMessage(message, kind: .error)
        }
    }
}
