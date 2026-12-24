// SPDX-License-Identifier: Apache-2.0
import SwiftUI
import UIKit

/// Pages that move over each other, with a toolbar button at the same place on
/// each one. The page lists the buttons that touches really reached, so a tap
/// that comes during a transition shows what it hit.
struct TransitionTestView: View {
    var body: some View {
        TransitionPages()
            .ignoresSafeArea()
            .toolbar(.hidden, for: .navigationBar)
    }
}

private struct TransitionPages: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        TransitionPage(.main, hits: TransitionHits()).inNavigation()
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

private final class TransitionHits {
    var names: [String] = []
}

private final class TransitionPage: UIViewController {
    enum Kind: String {
        case main = "Main", detail = "Detail", sheet = "Sheet"
    }

    private let kind: Kind
    private let hits: TransitionHits
    private let hitsLabel = UILabel()

    init(_ kind: Kind, hits: TransitionHits) {
        self.kind = kind
        self.hits = hits
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func inNavigation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.setToolbarHidden(false, animated: false)
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "\(kind.rawValue) page"
        view.backgroundColor = .systemBackground
        navigationItem.hidesBackButton = true
        hitsLabel.accessibilityIdentifier = "transition-hits"

        let actions: [UIAction] = switch kind {
        case .main: [
            UIAction(title: "Open detail") { [unowned self] _ in
                navigationController?.pushViewController(TransitionPage(.detail, hits: hits), animated: true)
            },
            UIAction(title: "Open sheet") { [unowned self] _ in
                present(TransitionPage(.sheet, hits: hits).inNavigation(), animated: true)
            }
        ]
        case .detail: [UIAction(title: "Go back") { [unowned self] _ in navigationController?.popViewController(animated: true) }]
        case .sheet: [UIAction(title: "Close sheet") { [unowned self] _ in dismiss(animated: true) }]
        }
        let stack = UIStackView(arrangedSubviews: [hitsLabel] + actions.map { UIButton(configuration: .bordered(), primaryAction: $0) })
        stack.axis = .vertical
        stack.spacing = 24
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 40)
        ])

        let name = "\(kind.rawValue) tool"
        toolbarItems = [UIBarButtonItem(title: name, primaryAction: UIAction(title: name) { [unowned self] _ in
            hits.names.append(name)
            showHits()
        })]
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showHits()
    }

    private func showHits() {
        hitsLabel.text = "Hits: " + (hits.names.isEmpty ? "none" : hits.names.joined(separator: ", "))
    }
}
