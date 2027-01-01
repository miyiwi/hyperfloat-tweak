# Theos entry point for the tweak sources in ../tweak.
export THEOS ?= $(HOME)/theos
export ARCHS = arm64e
export TARGET = iphone:clang:15.0:15.0
export DEBUG = 0
export FINALPACKAGE = 1
export ADDITIONAL_CFLAGS = -fobjc-arc -I../tweak

TWEAK_NAME = HyperFloat
HyperFloat_FILES = ../tweak/HFLog.m ../tweak/HFTopBar.m ../tweak/HFResizeHandle.m ../tweak/HFBootstrap.m ../tweak/HFCrash.m
HyperFloat_FRAMEWORKS = UIKit Foundation CoreGraphics

include $(THEOS)/makefiles/common.mk
include $(THEOS_MAKE_PATH)/tweak.mk
