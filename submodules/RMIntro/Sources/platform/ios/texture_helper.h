//
//  texture_helper.h
//  IntroOpenGL
//
//  Created by Ilya Rimchikov on 11/03/14.
//  Copyright (c) 2014 IntroOpenGL. All rights reserved.
//

#include "platform_gl.h"

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

GLuint setup_texture(NSString *fileName, UIColor *color);

// Patchgram: build a texture from an already-resolved UIImage, rasterized at `size`. Unlike
// setup_texture, this works for vector (SVG) asset-catalog images, which may have no backing
// CGImage. Returns -1 if the image is nil or cannot be rendered.
GLuint setup_texture_from_image(UIImage *image, CGSize size);

// Patchgram: a 1x1 fully transparent texture. Drawing a shape with it is a visual no-op, which
// lets us suppress a shape without touching the shared GL animation code.
GLuint setup_transparent_texture(void);
