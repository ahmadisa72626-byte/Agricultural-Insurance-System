;; Weather Oracle Integration Contract
;; Manages integration with weather data providers for parametric insurance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-oracle-not-authorized (err u101))
(define-constant err-invalid-data (err u102))
(define-constant err-location-not-found (err u103))
(define-constant err-oracle-already-registered (err u104))
(define-constant err-oracle-not-found (err u105))
(define-constant err-invalid-location (err u106))

;; Data Variables
(define-data-var oracle-count uint u0)
(define-data-var weather-reading-count uint u0)
(define-data-var location-count uint u0)

;; Data Maps

;; Oracle registry - tracks authorized weather data providers
(define-map oracles
  principal
  {
    is-active: bool,
    reputation-score: uint,
    total-submissions: uint,
    registered-at: uint
  }
)

;; Weather data readings
(define-map weather-readings
  uint ;; reading-id
  {
    location: (string-ascii 50),
    rainfall: uint,          ;; in millimeters
    temperature: uint,       ;; in celsius
    humidity: uint,          ;; percentage
    timestamp: uint,
    oracle: principal,
    block-height: uint
  }
)

;; Location-based weather tracking
(define-map location-weather-history
  (string-ascii 50) ;; location identifier
  {
    latest-reading-id: uint,
    total-readings: uint,
    first-reading-at: uint,
    last-reading-at: uint
  }
)

;; Location rainfall accumulation tracking (30-day periods)
(define-map location-rainfall-accumulation
  { location: (string-ascii 50), period-start: uint }
  {
    total-rainfall: uint,
    reading-count: uint,
    period-end: uint
  }
)

;; Geographic coordinates for locations
(define-map location-coordinates
  (string-ascii 50)
  {
    latitude: int,
    longitude: int,
    altitude: uint,
    registered-by: principal
  }
)

;; Public Functions

;; Register a new oracle
(define-public (register-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? oracles oracle)) err-oracle-already-registered)
    (map-set oracles oracle {
      is-active: true,
      reputation-score: u100,
      total-submissions: u0,
      registered-at: stacks-block-height
    })
    (var-set oracle-count (+ (var-get oracle-count) u1))
    (ok true)
  )
)

;; Deactivate an oracle
(define-public (deactivate-oracle (oracle principal))
  (let (
    (oracle-data (unwrap! (map-get? oracles oracle) err-oracle-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set oracles oracle (merge oracle-data { is-active: false }))
    (ok true)
  )
)

;; Reactivate an oracle
(define-public (activate-oracle (oracle principal))
  (let (
    (oracle-data (unwrap! (map-get? oracles oracle) err-oracle-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set oracles oracle (merge oracle-data { is-active: true }))
    (ok true)
  )
)

;; Register a geographic location
(define-public (register-location (location (string-ascii 50)) (latitude int) (longitude int) (altitude uint))
  (begin
    (asserts! (> (len location) u0) err-invalid-location)
    (map-set location-coordinates location {
      latitude: latitude,
      longitude: longitude,
      altitude: altitude,
      registered-by: tx-sender
    })
    (var-set location-count (+ (var-get location-count) u1))
    (ok true)
  )
)

;; Submit weather data (called by authorized oracles)
(define-public (submit-weather-data 
  (location (string-ascii 50))
  (rainfall uint)
  (temperature uint)
  (humidity uint)
)
  (let (
    (oracle-data (unwrap! (map-get? oracles tx-sender) err-oracle-not-authorized))
    (reading-id (var-get weather-reading-count))
    (current-time stacks-block-height)
  )
    ;; Validate oracle is active
    (asserts! (get is-active oracle-data) err-oracle-not-authorized)
    
    ;; Validate data ranges
    (asserts! (and (<= rainfall u1000) (<= temperature u60) (<= humidity u100)) err-invalid-data)
    (asserts! (> (len location) u0) err-invalid-location)
    
    ;; Store weather reading
    (map-set weather-readings reading-id {
      location: location,
      rainfall: rainfall,
      temperature: temperature,
      humidity: humidity,
      timestamp: current-time,
      oracle: tx-sender,
      block-height: current-time
    })
    
    ;; Update oracle statistics
    (map-set oracles tx-sender (merge oracle-data {
      total-submissions: (+ (get total-submissions oracle-data) u1)
    }))
    
    ;; Update location history
    (match (map-get? location-weather-history location)
      existing-history
        (map-set location-weather-history location {
          latest-reading-id: reading-id,
          total-readings: (+ (get total-readings existing-history) u1),
          first-reading-at: (get first-reading-at existing-history),
          last-reading-at: current-time
        })
      ;; First reading for this location
      (map-set location-weather-history location {
        latest-reading-id: reading-id,
        total-readings: u1,
        first-reading-at: current-time,
        last-reading-at: current-time
      })
    )
    
    ;; Update rainfall accumulation
    (update-rainfall-accumulation location rainfall current-time)
    
    ;; Increment reading counter
    (var-set weather-reading-count (+ reading-id u1))
    (ok reading-id)
  )
)

;; Update 30-day rainfall accumulation
(define-private (update-rainfall-accumulation (location (string-ascii 50)) (rainfall uint) (current-time uint))
  (let (
    (period-start (/ current-time u4320)) ;; Approximate 30-day blocks
    (period-key { location: location, period-start: period-start })
  )
    (match (map-get? location-rainfall-accumulation period-key)
      existing-data
        (map-set location-rainfall-accumulation period-key {
          total-rainfall: (+ (get total-rainfall existing-data) rainfall),
          reading-count: (+ (get reading-count existing-data) u1),
          period-end: current-time
        })
      ;; First reading in this period
      (map-set location-rainfall-accumulation period-key {
        total-rainfall: rainfall,
        reading-count: u1,
        period-end: current-time
      })
    )
    true
  )
)

;; Read-only Functions

;; Check if an oracle is authorized and active
(define-read-only (is-oracle-authorized (oracle principal))
  (match (map-get? oracles oracle)
    oracle-data (get is-active oracle-data)
    false
  )
)

;; Get oracle information
(define-read-only (get-oracle-info (oracle principal))
  (ok (map-get? oracles oracle))
)

;; Get weather reading by ID
(define-read-only (get-weather-reading (reading-id uint))
  (ok (map-get? weather-readings reading-id))
)

;; Get latest weather for a location
(define-read-only (get-latest-weather (location (string-ascii 50)))
  (match (map-get? location-weather-history location)
    history
      (ok (map-get? weather-readings (get latest-reading-id history)))
    (err err-location-not-found)
  )
)

;; Get location statistics
(define-read-only (get-location-stats (location (string-ascii 50)))
  (ok (map-get? location-weather-history location))
)

;; Get location coordinates
(define-read-only (get-location-coordinates (location (string-ascii 50)))
  (ok (map-get? location-coordinates location))
)

;; Get rainfall accumulation for a location and period
(define-read-only (get-rainfall-accumulation (location (string-ascii 50)) (period-start uint))
  (ok (map-get? location-rainfall-accumulation { location: location, period-start: period-start }))
)

;; Get total number of oracles
(define-read-only (get-oracle-count)
  (ok (var-get oracle-count))
)

;; Get total number of weather readings
(define-read-only (get-reading-count)
  (ok (var-get weather-reading-count))
)

;; Get total number of locations
(define-read-only (get-location-count)
  (ok (var-get location-count))
)

;; Get contract owner
(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: weather-oracle-integration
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

