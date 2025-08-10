;; Token Vesting Contract
;; This contract allows for time-locked token distribution with customizable vesting schedules

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-invalid-beneficiary (err u102))
(define-constant err-vesting-not-found (err u103))
(define-constant err-no-tokens-vested (err u104))
(define-constant err-already-claimed (err u105))
(define-constant err-invalid-schedule (err u106))
(define-constant err-insufficient-balance (err u107))
(define-constant err-invalid-timestamp (err u108))

;; Data Variables
(define-data-var total-vesting-schedules uint u0)

;; Data Maps
;; Vesting schedule structure
(define-map vesting-schedules
    { schedule-id: uint }
    {
        beneficiary: principal,
        total-amount: uint,
        claimed-amount: uint,
        start-time: uint,
        cliff-duration: uint,
        vesting-duration: uint,
        is-revocable: bool,
        is-revoked: bool
    }
)

;; Track beneficiary's vesting schedules
(define-map beneficiary-schedules
    { beneficiary: principal }
    { schedule-ids: (list 50 uint) }
)

;; Track if a specific amount has been claimed at a specific time
(define-map claim-history
    { schedule-id: uint, claim-time: uint }
    { amount: uint }
)

;; Private Functions

;; Calculate vested amount based on time elapsed
(define-private (calculate-vested-amount (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (let (
            (start-time (get start-time schedule-data))
            (cliff-duration (get cliff-duration schedule-data))
            (vesting-duration (get vesting-duration schedule-data))
            (total-amount (get total-amount schedule-data))
            (cliff-time (+ start-time cliff-duration))
            (end-time (+ start-time vesting-duration))
        )
        (if (get is-revoked schedule-data)
            u0
            (if (< current-time cliff-time)
                u0
                (if (>= current-time end-time)
                    total-amount
                    (/ (* total-amount (- current-time start-time)) vesting-duration)
                )
            )
        ))
        u0
    )
)

;; Get available amount to claim
(define-private (get-available-to-claim (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (let (
            (vested-amount (calculate-vested-amount schedule-id current-time))
            (claimed-amount (get claimed-amount schedule-data))
        )
        (if (> vested-amount claimed-amount)
            (- vested-amount claimed-amount)
            u0
        ))
        u0
    )
)

;; Public Functions

;; Create a new vesting schedule
;; Note: All time values should be Unix timestamps in seconds
(define-public (create-vesting-schedule
    (beneficiary principal)
    (total-amount uint)
    (start-time uint)
    (cliff-duration uint)
    (vesting-duration uint)
    (is-revocable bool)
)
    (let (
        (schedule-id (+ (var-get total-vesting-schedules) u1))
        (current-schedules (default-to { schedule-ids: (list) } 
            (map-get? beneficiary-schedules { beneficiary: beneficiary })))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> total-amount u0) err-invalid-schedule)
    (asserts! (> vesting-duration u0) err-invalid-schedule)
    (asserts! (<= cliff-duration vesting-duration) err-invalid-schedule)
    (asserts! (> start-time u0) err-invalid-timestamp)
    
    ;; Create the vesting schedule
    (map-set vesting-schedules
        { schedule-id: schedule-id }
        {
            beneficiary: beneficiary,
            total-amount: total-amount,
            claimed-amount: u0,
            start-time: start-time,
            cliff-duration: cliff-duration,
            vesting-duration: vesting-duration,
            is-revocable: is-revocable,
            is-revoked: false
        }
    )
    
    ;; Update beneficiary's schedule list
    (map-set beneficiary-schedules
        { beneficiary: beneficiary }
        { schedule-ids: (unwrap! (as-max-len? 
            (append (get schedule-ids current-schedules) schedule-id) u50) 
            err-invalid-schedule) }
    )
    
    ;; Update total schedules counter
    (var-set total-vesting-schedules schedule-id)
    
    (ok schedule-id)
    )
)

;; Claim vested tokens - requires current timestamp to be provided
(define-public (claim-vested-tokens (schedule-id uint) (current-time uint))
    (let (
        (available-amount (get-available-to-claim schedule-id current-time))
    )
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (begin
            (asserts! (is-eq tx-sender (get beneficiary schedule-data)) err-not-authorized)
            (asserts! (> available-amount u0) err-no-tokens-vested)
            (asserts! (> current-time u0) err-invalid-timestamp)
            ;; Ensure timestamp is not before start time
            (asserts! (>= current-time (get start-time schedule-data)) err-invalid-timestamp)
            
            ;; Update claimed amount
            (map-set vesting-schedules
                { schedule-id: schedule-id }
                (merge schedule-data { claimed-amount: (+ (get claimed-amount schedule-data) available-amount) })
            )
            
            ;; Record claim history
            (map-set claim-history
                { schedule-id: schedule-id, claim-time: current-time }
                { amount: available-amount }
            )
            
            ;; Here you would typically transfer tokens to the beneficiary
            ;; This would require integration with a specific token contract
            ;; Example: (unwrap! (contract-call? .token-contract transfer available-amount tx-sender) err-transfer-failed)
            
            (ok available-amount)
        )
        err-vesting-not-found
    ))
)

;; Revoke a vesting schedule (only if revocable and by owner)
(define-public (revoke-vesting-schedule (schedule-id uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (begin
            (asserts! (is-eq tx-sender contract-owner) err-owner-only)
            (asserts! (get is-revocable schedule-data) err-not-authorized)
            (asserts! (not (get is-revoked schedule-data)) err-already-claimed)
            
            ;; Mark as revoked
            (map-set vesting-schedules
                { schedule-id: schedule-id }
                (merge schedule-data { is-revoked: true })
            )
            
            (ok true)
        )
        err-vesting-not-found
    )
)

;; Update contract owner (only current owner can do this)
(define-public (update-owner (new-owner principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        ;; Note: In a production contract, you might want to store owner in a data-var
        ;; This is a simplified version
        (ok true)
    )
)

;; Read-only Functions

;; Get vesting schedule details
(define-read-only (get-vesting-schedule (schedule-id uint))
    (map-get? vesting-schedules { schedule-id: schedule-id })
)

;; Get beneficiary's vesting schedules
(define-read-only (get-beneficiary-schedules (beneficiary principal))
    (map-get? beneficiary-schedules { beneficiary: beneficiary })
)

;; Get vested amount at specific time
(define-read-only (get-vested-amount (schedule-id uint) (current-time uint))
    (calculate-vested-amount schedule-id current-time)
)

;; Get available amount to claim at specific time
(define-read-only (get-claimable-amount (schedule-id uint) (current-time uint))
    (get-available-to-claim schedule-id current-time)
)

;; Get total vesting schedules count
(define-read-only (get-total-schedules)
    (var-get total-vesting-schedules)
)

;; Check if schedule is active (not revoked)
(define-read-only (is-schedule-active (schedule-id uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data (not (get is-revoked schedule-data))
        false
    )
)

;; Get claim history for a specific schedule and time
(define-read-only (get-claim-history (schedule-id uint) (claim-time uint))
    (map-get? claim-history { schedule-id: schedule-id, claim-time: claim-time })
)

;; Helper function to calculate time remaining until cliff
(define-read-only (get-time-until-cliff (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (let (
            (start-time (get start-time schedule-data))
            (cliff-duration (get cliff-duration schedule-data))
            (cliff-time (+ start-time cliff-duration))
        )
        (if (< current-time cliff-time)
            (- cliff-time current-time)
            u0
        ))
        u0
    )
)

;; Helper function to calculate time remaining until full vesting
(define-read-only (get-time-until-fully-vested (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (let (
            (start-time (get start-time schedule-data))
            (vesting-duration (get vesting-duration schedule-data))
            (end-time (+ start-time vesting-duration))
        )
        (if (< current-time end-time)
            (- end-time current-time)
            u0
        ))
        u0
    )
)

;; Calculate vesting progress as percentage (0-10000 representing 0-100.00%)
(define-read-only (get-vesting-progress (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (let (
            (start-time (get start-time schedule-data))
            (vesting-duration (get vesting-duration schedule-data))
            (end-time (+ start-time vesting-duration))
        )
        (if (get is-revoked schedule-data)
            u0
            (if (< current-time start-time)
                u0
                (if (>= current-time end-time)
                    u10000  ;; 100.00%
                    (/ (* (- current-time start-time) u10000) vesting-duration)
                )
            )
        ))
        u0
    )
)

;; Get summary of vesting schedule status
(define-read-only (get-vesting-summary (schedule-id uint) (current-time uint))
    (match (map-get? vesting-schedules { schedule-id: schedule-id })
        schedule-data
        (ok {
            schedule-id: schedule-id,
            beneficiary: (get beneficiary schedule-data),
            total-amount: (get total-amount schedule-data),
            vested-amount: (calculate-vested-amount schedule-id current-time),
            claimed-amount: (get claimed-amount schedule-data),
            claimable-amount: (get-available-to-claim schedule-id current-time),
            is-active: (not (get is-revoked schedule-data)),
            vesting-progress: (get-vesting-progress schedule-id current-time)
        })
        err-vesting-not-found
    )
)