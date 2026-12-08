import Cocoa

final class AdvancedPrefsViewController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Advanced", comment: "Advanced preferences")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let button = NSButton(
            checkboxWithTitle: NSLocalizedString("Force QuickTime Compatibility", comment: "Advanced video preference"),
            target: nil,
            action: nil
        )
        button.bind(.value, to: NSUserDefaultsController.shared,
                    withKeyPath: "values.SBForceHvc1", options: nil)
        button.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView()
        root.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            button.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            button.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            button.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -24)
        ])
        view = root
    }
}
