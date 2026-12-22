package main

import (
	"io"
	"reflect"
	"testing"
	"text/template"
)

// TestSSVConfigTemplate renders config.yml.tmpl with ssvConfigData. The template belongs to the Kurtosis package
// (nodes/ssv/node.star renders it there; hive/run.sh copies it into the fixtures), so a field added to it for
// Kurtosis fails hive as the SSV nodes start, unless ssvConfigData gets it too. text/template only reports a
// missing field when it renders it, so this renders twice: with zero values, and with every field set, which
// takes each {{ if .Field }} branch.
func TestSSVConfigTemplate(t *testing.T) {
	tmpl, err := template.ParseFiles("../../../nodes/ssv/config.yml.tmpl")
	if err != nil {
		t.Fatal(err)
	}
	var allSet ssvConfigData
	v := reflect.ValueOf(&allSet).Elem()
	for i := range v.NumField() {
		switch f := v.Field(i); f.Kind() {
		case reflect.Bool:
			f.SetBool(true)
		case reflect.Int:
			f.SetInt(1)
		case reflect.String:
			f.SetString("x")
		default:
			t.Fatalf("ssvConfigData.%s: set a non-zero %s here", v.Type().Field(i).Name, f.Kind())
		}
	}
	for _, data := range []ssvConfigData{{}, allSet} {
		if err := tmpl.Execute(io.Discard, data); err != nil {
			t.Errorf("%v: give ssvConfigData the field, with the value nodes/ssv/node.star gives it", err)
		}
	}
}
