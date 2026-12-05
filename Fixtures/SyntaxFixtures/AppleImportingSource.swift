// Parses on Linux; type-checking it needs an Apple SDK, which Linux cannot provide.
// APEX uses this to prove that syntax parsing is not compilation.
import UIKit

final class DetailViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
    }
}
