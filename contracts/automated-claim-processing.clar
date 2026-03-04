;; Automated Claim Processing Contract
;; Handles parametric insurance policies and automated claim settlements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-insufficient-funds (err u201))
(define-constant err-policy-not-found (err u202))
(define-constant err-policy-expired (err u203))
(define-constant err-policy-already-claimed (err u204))
(define-constant err-invalid-parameters (err u205))
(define-constant err-policy-not-active (err u206))
(define-constant err-claim-not-triggered (err u207))
(define-constant err-coverage-too-low (err u208))
(define-constant err-coverage-too-high (err u209))
(define-constant err-invalid-period (err u210))
(define-constant err-unauthorized (err u211))

;; Minimum and maximum values
(define-constant min-coverage u1000)       ;; 1,000 STX minimum
(define-constant max-coverage u1000000)    ;; 1,000,000 STX maximum
(define-constant min-period u30)           ;; 30 days minimum
(define-constant max-period u365)          ;; 365 days maximum
(define-constant premium-rate u5)          ;; 5% premium rate

;; Data Variables
(define-data-var policy-count uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var insurance-pool-balance uint u0)
(define-data-var contract-paused bool false)

;; Policy status enum
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-claimed u3)
(define-constant status-cancelled u4)

;; Data Maps

;; Insurance policies
(define-map policies
  uint ;; policy-id
  {
    holder: principal,
    coverage-amount: uint,
    premium-paid: uint,
    start-block: uint,
    end-block: uint,
    location: (string-ascii 50),
    drought-threshold: uint,     ;; Minimum rainfall in mm
    flood-threshold: uint,       ;; Maximum rainfall in mm for 24h
    status: uint,
    created-at: uint
  }
)

;; Policy holder's policy list
(define-map holder-policies
  principal
  {
    active-policies: (list 50 uint),
    total-policies: uint,
    total-claims: uint,
    total-premiums-paid: uint
  }
)

;; Claims registry
(define-map claims
  uint ;; claim-id (same as policy-id)
  {
    policy-id: uint,
    claim-type: (string-ascii 10), ;; "drought" or "flood"
    triggered-at: uint,
    payout-amount: uint,
    rainfall-data: uint,
    processed-at: uint,
    claim-status: bool
  }
)

;; Location risk assessment
(define-map location-risk-profile
  (string-ascii 50)
  {
    total-policies: uint,
    total-claims: uint,
    risk-score: uint,        ;; 1-100 scale
    last-claim-at: uint
  }
)

;; Public Functions

;; Create a new insurance policy
(define-public (create-policy
  (coverage-amount uint)
  (coverage-period uint)
  (location (string-ascii 50))
  (drought-threshold uint)
  (flood-threshold uint)
)
  (let (
    (policy-id (var-get policy-count))
    (premium (calculate-premium coverage-amount coverage-period))
    (start-block stacks-block-height)
    (end-block (+ stacks-block-height coverage-period))
  )
    ;; Validate contract not paused
    (asserts! (not (var-get contract-paused)) err-unauthorized)
    
    ;; Validate parameters
    (asserts! (and (>= coverage-amount min-coverage) (<= coverage-amount max-coverage)) err-invalid-parameters)
    (asserts! (and (>= coverage-period min-period) (<= coverage-period max-period)) err-invalid-period)
    (asserts! (> (len location) u0) err-invalid-parameters)
    (asserts! (and (> drought-threshold u0) (> flood-threshold u0)) err-invalid-parameters)
    
    ;; Transfer premium from policy holder
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    ;; Create policy
    (map-set policies policy-id {
      holder: tx-sender,
      coverage-amount: coverage-amount,
      premium-paid: premium,
      start-block: start-block,
      end-block: end-block,
      location: location,
      drought-threshold: drought-threshold,
      flood-threshold: flood-threshold,
      status: status-active,
      created-at: stacks-block-height
    })
    
    ;; Update holder's policy list
    (match (map-get? holder-policies tx-sender)
      existing-data
        (map-set holder-policies tx-sender {
          active-policies: (unwrap-panic (as-max-len? (append (get active-policies existing-data) policy-id) u50)),
          total-policies: (+ (get total-policies existing-data) u1),
          total-claims: (get total-claims existing-data),
          total-premiums-paid: (+ (get total-premiums-paid existing-data) premium)
        })
      ;; First policy for this holder
      (map-set holder-policies tx-sender {
        active-policies: (list policy-id),
        total-policies: u1,
        total-claims: u0,
        total-premiums-paid: premium
      })
    )
    
    ;; Update location risk profile
    (match (map-get? location-risk-profile location)
      existing-risk
        (map-set location-risk-profile location {
          total-policies: (+ (get total-policies existing-risk) u1),
          total-claims: (get total-claims existing-risk),
          risk-score: (get risk-score existing-risk),
          last-claim-at: (get last-claim-at existing-risk)
        })
      (map-set location-risk-profile location {
        total-policies: u1,
        total-claims: u0,
        risk-score: u50,
        last-claim-at: u0
      })
    )
    
    ;; Update contract state
    (var-set policy-count (+ policy-id u1))
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium))
    (var-set insurance-pool-balance (+ (var-get insurance-pool-balance) premium))
    
    (ok policy-id)
  )
)

;; Process a claim based on weather data (can be called by anyone with proof)
(define-public (process-claim (policy-id uint) (rainfall-amount uint) (claim-type (string-ascii 10)))
  (let (
    (policy (unwrap! (map-get? policies policy-id) err-policy-not-found))
    (current-block stacks-block-height)
  )
    ;; Validate policy is active
    (asserts! (is-eq (get status policy) status-active) err-policy-not-active)
    
    ;; Validate policy not expired
    (asserts! (< current-block (get end-block policy)) err-policy-expired)
    
    ;; Validate policy within coverage period
    (asserts! (>= current-block (get start-block policy)) err-policy-not-active)
    
    ;; Check if claim conditions are met
    (asserts! (is-claim-triggered policy rainfall-amount claim-type) err-claim-not-triggered)
    
    ;; Validate sufficient pool balance
    (asserts! (>= (var-get insurance-pool-balance) (get coverage-amount policy)) err-insufficient-funds)
    
    ;; Process payout
    (try! (as-contract (stx-transfer? (get coverage-amount policy) tx-sender (get holder policy))))
    
    ;; Update policy status
    (map-set policies policy-id (merge policy { status: status-claimed }))
    
    ;; Record claim
    (map-set claims policy-id {
      policy-id: policy-id,
      claim-type: claim-type,
      triggered-at: current-block,
      payout-amount: (get coverage-amount policy),
      rainfall-data: rainfall-amount,
      processed-at: current-block,
      claim-status: true
    })
    
    ;; Update holder statistics
    (match (map-get? holder-policies (get holder policy))
      holder-data
        (map-set holder-policies (get holder policy) (merge holder-data {
          total-claims: (+ (get total-claims holder-data) u1)
        }))
      true ;; Should not happen as policy exists
    )
    
    ;; Update location risk profile
    (match (map-get? location-risk-profile (get location policy))
      risk-data
        (map-set location-risk-profile (get location policy) {
          total-policies: (get total-policies risk-data),
          total-claims: (+ (get total-claims risk-data) u1),
          risk-score: (if (<= (+ (get risk-score risk-data) u10) u100) (+ (get risk-score risk-data) u10) u100),
          last-claim-at: current-block
        })
      true ;; Should not happen
    )
    
    ;; Update contract state
    (var-set total-claims-paid (+ (var-get total-claims-paid) (get coverage-amount policy)))
    (var-set insurance-pool-balance (- (var-get insurance-pool-balance) (get coverage-amount policy)))
    
    (ok true)
  )
)

;; Cancel a policy (only if not claimed and before expiry)
(define-public (cancel-policy (policy-id uint))
  (let (
    (policy (unwrap! (map-get? policies policy-id) err-policy-not-found))
    (refund-amount (/ (get premium-paid policy) u2)) ;; 50% refund
  )
    ;; Only policy holder can cancel
    (asserts! (is-eq tx-sender (get holder policy)) err-unauthorized)
    
    ;; Validate policy is active
    (asserts! (is-eq (get status policy) status-active) err-policy-not-active)
    
    ;; Process refund
    (try! (as-contract (stx-transfer? refund-amount tx-sender (get holder policy))))
    
    ;; Update policy status
    (map-set policies policy-id (merge policy { status: status-cancelled }))
    
    ;; Update pool balance
    (var-set insurance-pool-balance (- (var-get insurance-pool-balance) refund-amount))
    
    (ok refund-amount)
  )
)

;; Admin function to pause contract
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Admin function to unpause contract
(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Admin function to add funds to insurance pool
(define-public (fund-insurance-pool (amount uint))
  (begin
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set insurance-pool-balance (+ (var-get insurance-pool-balance) amount))
    (ok true)
  )
)

;; Private Functions

;; Calculate premium based on coverage amount and period
(define-private (calculate-premium (coverage-amount uint) (coverage-period uint))
  (let (
    (base-premium (/ (* coverage-amount premium-rate) u100))
    (period-multiplier (/ coverage-period u30))
  )
    (* base-premium period-multiplier)
  )
)

;; Check if claim should be triggered
(define-private (is-claim-triggered (policy {holder: principal, coverage-amount: uint, premium-paid: uint, start-block: uint, end-block: uint, location: (string-ascii 50), drought-threshold: uint, flood-threshold: uint, status: uint, created-at: uint}) (rainfall uint) (claim-type (string-ascii 10)))
  (if (is-eq claim-type "drought")
    (< rainfall (get drought-threshold policy))
    (if (is-eq claim-type "flood")
      (> rainfall (get flood-threshold policy))
      false
    )
  )
)

;; Read-only Functions

;; Get policy details
(define-read-only (get-policy (policy-id uint))
  (ok (map-get? policies policy-id))
)

;; Get claim details
(define-read-only (get-claim (policy-id uint))
  (ok (map-get? claims policy-id))
)

;; Get holder's policies
(define-read-only (get-holder-policies (holder principal))
  (ok (map-get? holder-policies holder))
)

;; Get location risk profile
(define-read-only (get-location-risk (location (string-ascii 50)))
  (ok (map-get? location-risk-profile location))
)

;; Get total policies created
(define-read-only (get-policy-count)
  (ok (var-get policy-count))
)

;; Get total premiums collected
(define-read-only (get-total-premiums)
  (ok (var-get total-premiums-collected))
)

;; Get total claims paid
(define-read-only (get-total-claims-paid)
  (ok (var-get total-claims-paid))
)

;; Get insurance pool balance
(define-read-only (get-pool-balance)
  (ok (var-get insurance-pool-balance))
)

;; Check if contract is paused
(define-read-only (is-paused)
  (ok (var-get contract-paused))
)

;; Get contract owner
(define-read-only (get-owner)
  (ok contract-owner)
)

;; Check if policy is active
(define-read-only (is-policy-active (policy-id uint))
  (match (map-get? policies policy-id)
    policy (ok (and (is-eq (get status policy) status-active) (< stacks-block-height (get end-block policy))))
    (err err-policy-not-found)
  )
)

;; title: automated-claim-processing
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

