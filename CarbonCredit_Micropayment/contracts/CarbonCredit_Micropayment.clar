;; Carbon Credit Micropayments - Pay-Per-Use Environmental Impact
;; A smart contract for tracking and trading carbon credits with micropayment support

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-insufficient-balance (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-price (err u106))
(define-constant err-transfer-failed (err u107))

;; Micro-STX conversion (1 STX = 1,000,000 micro-STX)
(define-constant micro-stx-multiplier u1000000)

;; Data Variables
(define-data-var transaction-counter uint u0)
(define-data-var credit-price-per-ton uint u100) ;; Price in micro-STX per ton of CO2
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-retired uint u0)

;; Data Maps

;; User carbon credit balances (in grams of CO2 offset)
(define-map user-balances 
  principal 
  {
    credits: uint,
    total-purchased: uint,
    total-spent: uint,
    last-activity: uint
  }
)

;; Activity tracking - each environmental action
(define-map activities
  uint ;; activity-id
  {
    user: principal,
    activity-type: (string-ascii 50),
    carbon-impact: uint, ;; in grams of CO2
    credits-used: uint,
    timestamp: uint,
    verified: bool
  }
)

;; Credit packages for purchase
(define-map credit-packages
  uint ;; package-id
  {
    name: (string-ascii 50),
    credits: uint, ;; in grams
    price: uint, ;; in micro-STX
    active: bool
  }
)

;; Verifier registry
(define-map verifiers
  principal
  {
    active: bool,
    verifications-count: uint
  }
)

;; Transaction history
(define-map transactions
  uint ;; transaction-id
  {
    from: principal,
    to: (optional principal),
    amount: uint,
    tx-type: (string-ascii 20),
    timestamp: uint
  }
)

;; Read-only functions

(define-read-only (get-balance (user principal))
  (default-to 
    {credits: u0, total-purchased: u0, total-spent: u0, last-activity: u0}
    (map-get? user-balances user)
  )
)

(define-read-only (get-activity (activity-id uint))
  (map-get? activities activity-id)
)

(define-read-only (get-credit-package (package-id uint))
  (map-get? credit-packages package-id)
)

(define-read-only (get-credit-price)
  (var-get credit-price-per-ton)
)

(define-read-only (get-total-stats)
  {
    total-issued: (var-get total-credits-issued),
    total-retired: (var-get total-credits-retired),
    current-price: (var-get credit-price-per-ton),
    transaction-count: (var-get transaction-counter)
  }
)

(define-read-only (is-verifier (user principal))
  (default-to false (get active (map-get? verifiers user)))
)

(define-read-only (get-transaction (tx-id uint))
  (map-get? transactions tx-id)
)

(define-read-only (calculate-package-price (credits uint))
  ;; Calculate price based on credits (in grams) and current rate
  ;; Convert to tons, multiply by price per ton
  (/ (* credits (var-get credit-price-per-ton)) u1000000)
)

;; Private functions

(define-private (increment-counter)
  (let ((current (var-get transaction-counter)))
    (var-set transaction-counter (+ current u1))
    current
  )
)

(define-private (record-transaction (from principal) (to (optional principal)) (amount uint) (tx-type (string-ascii 20)))
  (let ((tx-id (increment-counter)))
    (map-set transactions tx-id {
      from: from,
      to: to,
      amount: amount,
      tx-type: tx-type,
      timestamp: tx-id
    })
    tx-id
  )
)

;; Public functions

;; Initialize contract with default credit packages
(define-public (initialize-packages)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Small package: 1kg CO2 offset
    (map-set credit-packages u1 {
      name: "Eco Starter",
      credits: u1000000, ;; 1,000,000 grams = 1 ton
      price: u100,
      active: true
    })
    
    ;; Medium package: 5kg CO2 offset
    (map-set credit-packages u2 {
      name: "Green Commuter",
      credits: u5000000,
      price: u450,
      active: true
    })
    
    ;; Large package: 10kg CO2 offset
    (map-set credit-packages u3 {
      name: "Climate Champion",
      credits: u10000000,
      price: u850,
      active: true
    })
    
    (ok true)
  )
)

;; Purchase carbon credits
(define-public (purchase-credits (package-id uint))
  (let (
    (package (unwrap! (map-get? credit-packages package-id) err-not-found))
    (buyer tx-sender)
    (current-balance (get-balance buyer))
  )
    (asserts! (get active package) err-not-found)
    (asserts! (> (get price package) u0) err-invalid-price)
    
    ;; Transfer payment to contract
    (try! (stx-transfer? (get price package) buyer (as-contract tx-sender)))
    
    ;; Update user balance
    (map-set user-balances buyer {
      credits: (+ (get credits current-balance) (get credits package)),
      total-purchased: (+ (get total-purchased current-balance) (get credits package)),
      total-spent: (+ (get total-spent current-balance) (get price package)),
      last-activity: (increment-counter)
    })
    
    ;; Update total credits issued
    (var-set total-credits-issued (+ (var-get total-credits-issued) (get credits package)))
    
    ;; Record transaction
    (record-transaction buyer none (get credits package) "purchase")
    
    (ok {credits-purchased: (get credits package), price-paid: (get price package)})
  )
)

;; Record environmental activity (pay-per-use)
(define-public (record-activity (activity-type (string-ascii 50)) (carbon-impact uint))
  (let (
    (user tx-sender)
    (user-balance (get-balance user))
    (activity-id (increment-counter))
  )
    (asserts! (> carbon-impact u0) err-invalid-amount)
    (asserts! (>= (get credits user-balance) carbon-impact) err-insufficient-balance)
    
    ;; Deduct credits from user balance
    (map-set user-balances user {
      credits: (- (get credits user-balance) carbon-impact),
      total-purchased: (get total-purchased user-balance),
      total-spent: (get total-spent user-balance),
      last-activity: activity-id
    })
    
    ;; Record activity
    (map-set activities activity-id {
      user: user,
      activity-type: activity-type,
      carbon-impact: carbon-impact,
      credits-used: carbon-impact,
      timestamp: activity-id,
      verified: false
    })
    
    ;; Update retired credits
    (var-set total-credits-retired (+ (var-get total-credits-retired) carbon-impact))
    
    ;; Record transaction
    (record-transaction user none carbon-impact "activity")
    
    (ok {activity-id: activity-id, credits-used: carbon-impact})
  )
)

;; Transfer credits between users
(define-public (transfer-credits (recipient principal) (amount uint))
  (let (
    (sender tx-sender)
    (sender-balance (get-balance sender))
    (recipient-balance (get-balance recipient))
  )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= (get credits sender-balance) amount) err-insufficient-balance)
    
    ;; Update sender balance
    (map-set user-balances sender {
      credits: (- (get credits sender-balance) amount),
      total-purchased: (get total-purchased sender-balance),
      total-spent: (get total-spent sender-balance),
      last-activity: (increment-counter)
    })
    
    ;; Update recipient balance
    (map-set user-balances recipient {
      credits: (+ (get credits recipient-balance) amount),
      total-purchased: (get total-purchased recipient-balance),
      total-spent: (get total-spent recipient-balance),
      last-activity: (increment-counter)
    })
    
    ;; Record transaction
    (record-transaction sender (some recipient) amount "transfer")
    
    (ok {transferred: amount, to: recipient})
  )
)

;; Verify an activity (verifier only)
(define-public (verify-activity (activity-id uint))
  (let (
    (activity (unwrap! (map-get? activities activity-id) err-not-found))
    (verifier-info (unwrap! (map-get? verifiers tx-sender) err-unauthorized))
  )
    (asserts! (get active verifier-info) err-unauthorized)
    (asserts! (not (get verified activity)) err-already-exists)
    
    ;; Update activity verification status
    (map-set activities activity-id (merge activity {verified: true}))
    
    ;; Update verifier stats
    (map-set verifiers tx-sender (merge verifier-info {
      verifications-count: (+ (get verifications-count verifier-info) u1)
    }))
    
    (ok true)
  )
)

;; Admin functions

(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set verifiers verifier {active: true, verifications-count: u0}))
  )
)

(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set verifiers verifier {active: false, verifications-count: u0}))
  )
)

(define-public (update-credit-price (new-price uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-price u0) err-invalid-price)
    (var-set credit-price-per-ton new-price)
    (ok new-price)
  )
)

(define-public (add-credit-package (package-id uint) (name (string-ascii 50)) (credits uint) (price uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> credits u0) err-invalid-amount)
    (asserts! (> price u0) err-invalid-price)
    (ok (map-set credit-packages package-id {
      name: name,
      credits: credits,
      price: price,
      active: true
    }))
  )
)

(define-public (deactivate-package (package-id uint))
  (let ((package (unwrap! (map-get? credit-packages package-id) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set credit-packages package-id (merge package {active: false})))
  )
)

;; Withdraw contract balance (owner only)
(define-public (withdraw (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (as-contract (stx-transfer? amount tx-sender contract-owner))
  )
)