pub mod types;

#[cfg(not(target_os = "android"))]
pub mod decoder;
#[cfg(not(target_os = "android"))]
pub mod exporter;
#[cfg(not(target_os = "android"))]
pub mod locator;
#[cfg(not(target_os = "android"))]
pub mod probe;
#[cfg(not(target_os = "android"))]
pub mod stream;

#[cfg(all(test, not(target_os = "android")))]
mod tests;
