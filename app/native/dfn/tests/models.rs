#![cfg(feature = "embedded-models")]
use destinova_dfn::{dfn_create, dfn_frame_length, dfn_free, dfn_process, dfn_sample_rate};

#[test]
fn both_models_process_audio() {
    for model in [0, 1] {
        let handle = dfn_create(model, 100.0);
        assert!(!handle.is_null());
        assert_eq!(dfn_frame_length(handle), 480);
        assert_eq!(dfn_sample_rate(handle), 48000);
        let input = std::array::from_fn::<_, 480, _>(|i| (i as f32 * 0.05).sin() * 0.1);
        let mut output = [0.0; 480];
        for _ in 0..5 {
            assert!(dfn_process(handle, input.as_ptr(), output.as_mut_ptr()).is_finite());
            assert!(output.iter().all(|sample| sample.is_finite()));
        }
        dfn_free(handle);
    }
}
