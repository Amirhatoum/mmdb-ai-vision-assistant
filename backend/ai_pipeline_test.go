package main

import (
	"math"
	"testing"
)

func TestValidateDetectionResultAcceptsRelativeOnlyMetadata(t *testing.T) {
	result := DetectionResult{
		ProcessingMS: 42,
		Profile:      "balanced",
		DistanceUnit: "relative-only",
		Objects: []Detection{{
			Name: "person", Confidence: 0.9, Source: "yolo26n",
			Kind: "object", SpatialPosition: "center",
			RelativeProximity: "near", VisualPriority: "high",
			Box: &BoundingBox{Left: 0.2, Top: 0.1, Right: 0.8, Bottom: 0.9},
		}},
	}
	if err := validateDetectionResult(&result); err != nil {
		t.Fatalf("expected valid result: %v", err)
	}
}

func TestValidateDetectionResultRejectsInvalidConfidenceAndMeters(t *testing.T) {
	result := DetectionResult{
		DistanceUnit: "meters",
		Objects:      []Detection{{Name: "person", Confidence: math.NaN()}},
	}
	if err := validateDetectionResult(&result); err == nil {
		t.Fatal("expected unsafe detection metadata to be rejected")
	}
}

func TestValidateDetectionResultFillsBackwardCompatibleMetadata(t *testing.T) {
	result := DetectionResult{Objects: []Detection{{Name: "chair", Confidence: 0.8}}}
	if err := validateDetectionResult(&result); err != nil {
		t.Fatalf("expected valid legacy result: %v", err)
	}
	if result.Objects[0].RelativeProximity != "unknown" ||
		result.Objects[0].Kind != "object" {
		t.Fatal("expected conservative metadata defaults")
	}
}

func TestValidateDetectionResultAcceptsBoundedGroundSegmentation(t *testing.T) {
	result := DetectionResult{
		Objects: []Detection{},
		GroundSegmentation: &GroundSegmentation{
			Status: "observed", Source: "licensed-sidewalk-model",
			CenterPathCoverage: 0.72,
			Regions: []GroundSurfaceRegion{{
				Name: "sidewalk", Confidence: 0.91, ConfidenceAvailable: true,
				Coverage: 0.48, CenterCoverage: 0.72,
			}},
		},
	}
	if err := validateDetectionResult(&result); err != nil {
		t.Fatalf("valid ground segmentation rejected: %v", err)
	}
	result.GroundSegmentation.Regions[0].ConfidenceAvailable = false
	if err := validateDetectionResult(&result); err == nil {
		t.Fatal("invented semantic confidence was accepted")
	}
	result.GroundSegmentation.Regions[0].ConfidenceAvailable = true
	result.GroundSegmentation.CenterPathCoverage = 1.1
	if err := validateDetectionResult(&result); err == nil {
		t.Fatal("out-of-range ground coverage was accepted")
	}
}
