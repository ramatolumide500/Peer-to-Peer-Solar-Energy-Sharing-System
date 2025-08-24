;; Energy Production Tracker Contract
;; Tracks real-time solar energy production and consumption data

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-PANEL-NOT-FOUND (err u201))
(define-constant ERR-INVALID-PRODUCTION (err u202))
(define-constant ERR-INVALID-TIMESTAMP (err u203))
(define-constant ERR-DATA-EXISTS (err u204))

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var current-day uint u0)

;; Data Maps
(define-map daily-production
  { panel-id: uint, day: uint }
  {
    total-kwh: uint,
    peak-watts: uint,
    hours-active: uint,
    grid-export-kwh: uint,
    self-consumption-kwh: uint,
    timestamp: uint
  }
)

(define-map hourly-production
  { panel-id: uint, day: uint, hour: uint }
  {
    production-wh: uint,
    consumption-wh: uint,
    net-export-wh: uint,
    timestamp: uint
  }
)

(define-map panel-totals
  { panel-id: uint }
  {
    lifetime-kwh: uint,
    total-grid-export: uint,
    total-self-consumption: uint,
    days-active: uint,
    last-update: uint
  }
)

(define-map excess-energy-available
  { panel-id: uint }
  {
    available-kwh: uint,
    price-per-kwh: uint,
    available-until: uint,
    reserved-kwh: uint
  }
)

;; Public Functions

;; Record daily production data
(define-public (record-daily-production
  (panel-id uint)
  (day uint)
  (total-kwh uint)
  (peak-watts uint)
  (hours-active uint)
  (grid-export-kwh uint)
  (self-consumption-kwh uint))
  (let
    (
      (current-totals (default-to
        { lifetime-kwh: u0, total-grid-export: u0, total-self-consumption: u0,
          days-active: u0, last-update: u0 }
        (map-get? panel-totals { panel-id: panel-id })))
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> total-kwh u0) ERR-INVALID-PRODUCTION)
    (asserts! (is-none (map-get? daily-production { panel-id: panel-id, day: day })) ERR-DATA-EXISTS)

    ;; Record daily data
    (map-set daily-production
      { panel-id: panel-id, day: day }
      {
        total-kwh: total-kwh,
        peak-watts: peak-watts,
        hours-active: hours-active,
        grid-export-kwh: grid-export-kwh,
        self-consumption-kwh: self-consumption-kwh,
        timestamp: block-height
      }
    )

    ;; Update panel totals
    (map-set panel-totals
      { panel-id: panel-id }
      {
        lifetime-kwh: (+ (get lifetime-kwh current-totals) total-kwh),
        total-grid-export: (+ (get total-grid-export current-totals) grid-export-kwh),
        total-self-consumption: (+ (get total-self-consumption current-totals) self-consumption-kwh),
        days-active: (+ (get days-active current-totals) u1),
        last-update: block-height
      }
    )

    ;; Calculate and set available excess energy
    (if (> grid-export-kwh u0)
      (map-set excess-energy-available
        { panel-id: panel-id }
        {
          available-kwh: grid-export-kwh,
          price-per-kwh: u50, ;; Default price in micro-STX per kWh
          available-until: (+ block-height u144), ;; Available for 24 hours
          reserved-kwh: u0
        }
      )
      true
    )

    (ok true)
  )
)

;; Record hourly production data
(define-public (record-hourly-production
  (panel-id uint)
  (day uint)
  (hour uint)
  (production-wh uint)
  (consumption-wh uint))
  (let
    (
      (net-export (if (> production-wh consumption-wh)
        (- production-wh consumption-wh) u0))
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (< hour u24) ERR-INVALID-TIMESTAMP)

    (map-set hourly-production
      { panel-id: panel-id, day: day, hour: hour }
      {
        production-wh: production-wh,
        consumption-wh: consumption-wh,
        net-export-wh: net-export,
        timestamp: block-height
      }
    )

    (ok true)
  )
)

;; Update excess energy availability
(define-public (update-excess-energy
  (panel-id uint)
  (available-kwh uint)
  (price-per-kwh uint))
  (let
    (
      (current-excess (map-get? excess-energy-available { panel-id: panel-id }))
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)

    (map-set excess-energy-available
      { panel-id: panel-id }
      {
        available-kwh: available-kwh,
        price-per-kwh: price-per-kwh,
        available-until: (+ block-height u144),
        reserved-kwh: (default-to u0 (get reserved-kwh current-excess))
      }
    )

    (ok true)
  )
)

;; Reserve excess energy for trading
(define-public (reserve-excess-energy (panel-id uint) (kwh-to-reserve uint))
  (let
    (
      (current-excess (unwrap! (map-get? excess-energy-available { panel-id: panel-id }) ERR-PANEL-NOT-FOUND))
      (available (- (get available-kwh current-excess) (get reserved-kwh current-excess)))
    )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (>= available kwh-to-reserve) ERR-INVALID-PRODUCTION)

    (map-set excess-energy-available
      { panel-id: panel-id }
      (merge current-excess
        { reserved-kwh: (+ (get reserved-kwh current-excess) kwh-to-reserve) })
    )

    (ok true)
  )
)

;; Read-only Functions

;; Get daily production data
(define-read-only (get-daily-production (panel-id uint) (day uint))
  (map-get? daily-production { panel-id: panel-id, day: day })
)

;; Get hourly production data
(define-read-only (get-hourly-production (panel-id uint) (day uint) (hour uint))
  (map-get? hourly-production { panel-id: panel-id, day: day, hour: hour })
)

;; Get panel lifetime totals
(define-read-only (get-panel-totals (panel-id uint))
  (map-get? panel-totals { panel-id: panel-id })
)

;; Get available excess energy
(define-read-only (get-excess-energy (panel-id uint))
  (map-get? excess-energy-available { panel-id: panel-id })
)

;; Calculate average daily production
(define-read-only (get-average-daily-production (panel-id uint))
  (match (map-get? panel-totals { panel-id: panel-id })
    totals (if (> (get days-active totals) u0)
      (some (/ (get lifetime-kwh totals) (get days-active totals)))
      (some u0))
    none
  )
)

;; Check if panel has excess energy available
(define-read-only (has-excess-energy (panel-id uint))
  (match (map-get? excess-energy-available { panel-id: panel-id })
    excess (and
      (> (get available-kwh excess) (get reserved-kwh excess))
      (> (get available-until excess) block-height))
    false
  )
)

;; Get unreserved excess energy
(define-read-only (get-unreserved-excess (panel-id uint))
  (match (map-get? excess-energy-available { panel-id: panel-id })
    excess (- (get available-kwh excess) (get reserved-kwh excess))
    u0
  )
)

;; Admin Functions

;; Pause contract
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

;; Resume contract
(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)
