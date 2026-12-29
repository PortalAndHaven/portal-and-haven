// The files that the sessions of the demo name. "Open File" shows them.
struct DemoFile {
    let path: String
    let text: String

    static let paymentService = DemoFile(path: "app/Services/PaymentService.php", text: """
    <?php

    namespace App\\Services;

    use App\\Models\\Payment;

    class PaymentService
    {
        private const MOST_RETRIES = 3;

        public function charge(Payment $payment): bool
        {
            if ($payment->isPaid()) {
                return true;
            }

            return $this->retry($payment);
        }

        private function retry(Payment $payment): bool
        {
            if ($payment->retries >= self::MOST_RETRIES) {
                return false;
            }

            $payment->increment('retries');

            return $payment->attempt();
        }
    }

    """)

    static let migration = DemoFile(path: "database/migrations/2026_12_03_retries.php", text: """
    <?php

    use Illuminate\\Database\\Migrations\\Migration;
    use Illuminate\\Database\\Schema\\Blueprint;
    use Illuminate\\Support\\Facades\\Schema;

    return new class extends Migration
    {
        public function up(): void
        {
            Schema::table('payments', function (Blueprint $table) {
                $table->unsignedTinyInteger('retries')->default(0);
                $table->timestamp('next_attempt_at')->nullable();
                $table->string('last_error')->nullable();

                $table->index('next_attempt_at');
            });
        }

        public function down(): void
        {
            Schema::table('payments', function (Blueprint $table) {
                $table->dropIndex(['next_attempt_at']);

                $table->dropColumn([
                    'retries',
                    'next_attempt_at',
                    'last_error',
                ]);
            });
        }
    };

    """)

    static let taxRates = DemoFile(path: "app/Checkout/TaxRates.php", text: """
    <?php

    namespace App\\Checkout;

    class TaxRates
    {
        public const RATES = [
            'NL' => 21,
            'DE' => 19,
        ];

        public function for(string $country): ?int
        {
            return self::RATES[$country] ?? null;
        }
    }

    """)

    static let productSearch = DemoFile(path: "app/Search/ProductSearch.php", text: """
    <?php

    namespace App\\Search;

    use App\\Models\\Product;
    use Illuminate\\Support\\Collection;

    class ProductSearch
    {
        /** @return Collection<int, Product> */
        public function byName(string $name): Collection
        {
            return Product::query()
                ->where('name', 'like', "%{$name}%")
                ->orderBy('name')
                ->get();
        }
    }

    """)

    static let refundEmails = DemoFile(path: "docs/refund-emails.md", text: """
    # Refund emails

    A customer gets an email after each refund.

    | Refund | Email |
    | --- | --- |
    | The complete order | "Your order is refunded" |
    | One product | "We refunded a part of your order" |

    - [x] The two texts
    - [ ] The tests

    """)

    static let all = [paymentService, migration, taxRates, productSearch, refundEmails]
}
