//
//  MTIFunctionArgumentsEncoder.m
//  MetalPetal
//
//  Created by YuAo on 2020/7/11.
//

#import "MTIFunctionArgumentsEncoder.h"
#import "MTIDefer.h"
#import "MTIVector.h"
#import "MTIError.h"
#import "MTIBuffer.h"

static const MTLDataType MTIArgumentDataTypeInvalid = (MTLDataType)NSIntegerMax;

static inline void MTIArgumentsEncoderEncodeBytes(MTLFunctionType functionType, id<MTLCommandEncoder> encoder, const void * bytes, NSUInteger length, NSUInteger index) {
    switch (functionType) {
        case MTLFunctionTypeFragment:
            [(id<MTLRenderCommandEncoder>)encoder setFragmentBytes:bytes length:length atIndex:index];
            break;
        case MTLFunctionTypeVertex:
            [(id<MTLRenderCommandEncoder>)encoder setVertexBytes:bytes length:length atIndex:index];
            break;
        case MTLFunctionTypeKernel:
            if ([encoder conformsToProtocol:@protocol(MTLComputeCommandEncoder)]) {
                [(id<MTLComputeCommandEncoder>)encoder setBytes:bytes length:length atIndex:index];
            } else if ([encoder conformsToProtocol:@protocol(MTLRenderCommandEncoder)]) {
                #if TARGET_OS_IPHONE && !TARGET_OS_MACCATALYST && !TARGET_OS_TV
                [(id<MTLRenderCommandEncoder>)encoder setTileBytes:bytes length:length atIndex:index];
                #endif
            } else {
                @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"Unsupported command encoder." userInfo:nil];
            }
            break;
        default:
            break;
    }
}

static inline void MTIArgumentsEncoderEncodeBuffer(MTLFunctionType functionType, id<MTLCommandEncoder> encoder, id<MTLBuffer> buffer, NSUInteger index) {
    switch (functionType) {
        case MTLFunctionTypeFragment:
            [(id<MTLRenderCommandEncoder>)encoder setFragmentBuffer:buffer offset:0 atIndex:index];
            break;
        case MTLFunctionTypeVertex:
            [(id<MTLRenderCommandEncoder>)encoder setVertexBuffer:buffer offset:0 atIndex:index];
            break;
        case MTLFunctionTypeKernel:
            if ([encoder conformsToProtocol:@protocol(MTLComputeCommandEncoder)]) {
                [(id<MTLComputeCommandEncoder>)encoder setBuffer:buffer offset:0 atIndex:index];
            } else if ([encoder conformsToProtocol:@protocol(MTLRenderCommandEncoder)]) {
                #if TARGET_OS_IPHONE && !TARGET_OS_MACCATALYST && !TARGET_OS_TV
                [(id<MTLRenderCommandEncoder>)encoder setTileBuffer:buffer offset:0 atIndex:index];
                #endif
            } else {
                @throw [NSException exceptionWithName:NSInternalInconsistencyException reason:@"Unsupported command encoder." userInfo:nil];
            }
            break;
        default:
            break;
    }
}

__attribute__((objc_subclassing_restricted))
@interface MTIFunctionArgumentEncodingProxyImplementation: NSObject <MTIFunctionArgumentEncodingProxy>

@property (nonatomic) BOOL used;
@property (nonatomic, strong) NSError *error;
@property (nonatomic, strong, readonly) id<MTLCommandEncoder> encoder;
@property (nonatomic, strong, readonly) id<MTLBinding> argument;
@property (nonatomic, readonly) MTLFunctionType functionType;

@end

@implementation MTIFunctionArgumentEncodingProxyImplementation

- (instancetype)initWithEncoder:(id<MTLCommandEncoder>)encoder functionType:(MTLFunctionType)functionType argument:(id<MTLBinding>)argument {
    if (self = [super init]) {
        _encoder = encoder;
        _functionType = functionType;
        _argument = argument;
        _used = NO;
        _error = nil;
    }
    return self;
}

- (void)encodeBytes:(const void *)bytes length:(NSUInteger)length {
    NSAssert(_encoder != nil, @"An encoding proxy can only encode/reportError once.");
    if (_encoder) {
        id<MTLBufferBinding> bufferBinding = [_argument conformsToProtocol:@protocol(MTLBufferBinding)] ? (id<MTLBufferBinding>)_argument : nil;
        NSUInteger expectedSize = bufferBinding.bufferDataSize;
        NSUInteger index = _argument.index;
        if (expectedSize == 0 || index == NSNotFound) {
            _error = MTIErrorCreate(MTIErrorUnsupportedParameterType, (@{@"Argument": _argument}));
            _used = YES;
        } else if (length != expectedSize) {
            _error = MTIErrorCreate(MTIErrorParameterDataSizeMismatch, (@{@"Argument": _argument}));
            _used = YES;
        } else {
            MTIArgumentsEncoderEncodeBytes(_functionType, _encoder, bytes, length, index);
            _used = YES;
        }
        _encoder = nil;
        _argument = nil;
    }
}

- (void)invalidate {
    _encoder = nil;
    _argument = nil;
}

@end

@implementation MTIFunctionArgumentsEncoder

+ (BOOL)encodeArguments:(NSArray<id<MTLBinding>> *)arguments values:(NSDictionary<NSString *,id> *)parameters functionType:(MTLFunctionType)functionType encoder:(id<MTLCommandEncoder>)encoder error:(NSError * __autoreleasing *)inOutError {

    for (id<MTLBinding> binding in arguments) {
        if (binding.type != MTLBindingTypeBuffer) {
            continue;
        }
        NSString *argumentName = binding.name;
        if (argumentName.length == 0) {
            continue;
        }
        id value = parameters[argumentName];
        if (!value) {
            continue;
        }

        id<MTLBufferBinding> bufferBinding = (id<MTLBufferBinding>)binding;
        NSUInteger index = binding.index;
        NSUInteger dataSize = bufferBinding.bufferDataSize;
        MTLDataType dataType = bufferBinding.bufferDataType;

        if (index == NSNotFound || dataSize == 0 || dataType == MTIArgumentDataTypeInvalid) {
            if (inOutError != nil) {
                *inOutError = MTIErrorCreate(MTIErrorUnsupportedParameterType, (@{@"Argument": binding, @"Value": value ?: [NSNull null]}));
            }
            return NO;
        }

        if ([value isKindOfClass:[NSNumber class]]) {
            NSNumber *number = value;
            switch (dataType) {
                case MTLDataTypeBool: {
                    bool b = (bool)number.boolValue;
                    NSAssert(sizeof(b) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &b, sizeof(b), index);
                } break;
                case MTLDataTypeInt: {
                    int i = number.intValue;
                    NSAssert(sizeof(i) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &i, sizeof(i), index);
                } break;
                case MTLDataTypeUInt: {
                    unsigned int i = number.unsignedIntValue;
                    NSAssert(sizeof(i) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &i, sizeof(i), index);
                } break;
                case MTLDataTypeChar: {
                    char c = number.charValue;
                    NSAssert(sizeof(c) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &c, sizeof(c), index);
                } break;
                case MTLDataTypeUChar: {
                    unsigned char c = number.unsignedCharValue;
                    NSAssert(sizeof(c) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &c, sizeof(c), index);
                } break;
                case MTLDataTypeShort: {
                    short s = number.shortValue;
                    NSAssert(sizeof(s) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &s, sizeof(s), index);
                } break;
                case MTLDataTypeUShort: {
                    unsigned short s = number.unsignedShortValue;
                    NSAssert(sizeof(s) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &s, sizeof(s), index);
                } break;
                case MTLDataTypeFloat: {
                    float f = number.floatValue;
                    NSAssert(sizeof(f) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &f, sizeof(f), index);
                } break;
                case MTLDataTypeHalf: {
                    float f = number.floatValue;
                    __fp16 h = f;
                    NSAssert(sizeof(h) == dataSize, @"");
                    MTIArgumentsEncoderEncodeBytes(functionType, encoder, &h, sizeof(h), index);
                } break;
                default: {
                    if (inOutError != nil) {
                        *inOutError = MTIErrorCreate(MTIErrorParameterDataTypeMismatch, (@{@"Argument": binding, @"Value": value}));
                    }
                    return NO;
                } break;
            }
        } else if ([value isKindOfClass:[NSValue class]]) {
            NSValue *nsValue = (NSValue *)value;
            NSUInteger size;
            NSGetSizeAndAlignment(nsValue.objCType, &size, NULL);
            void *valuePtr = malloc(size);
            [nsValue getValue:valuePtr];
            @MTI_DEFER {
                free(valuePtr);
            };
            if (dataSize != size) {
                if (inOutError != nil) {
                    *inOutError = MTIErrorCreate(MTIErrorParameterDataSizeMismatch, (@{@"Argument": binding, @"Value": value}));
                }
                return NO;
            }
            MTIArgumentsEncoderEncodeBytes(functionType, encoder, valuePtr, size, index);
        } else if ([value isKindOfClass:[NSData class]]) {
            NSData *data = (NSData *)value;
            MTIArgumentsEncoderEncodeBytes(functionType, encoder, data.bytes, data.length, index);
        } else if ([value isKindOfClass:[MTIVector class]]) {
            MTIVector *vector = (MTIVector *)value;
            MTIArgumentsEncoderEncodeBytes(functionType, encoder, vector.bytes, vector.byteLength, index);
        } else if ([value isKindOfClass:[MTIDataBuffer class]]) {
            MTIDataBuffer *dataBuffer = (MTIDataBuffer *)value;
            id<MTLBuffer> buffer = [dataBuffer bufferForDevice:encoder.device];
            MTIArgumentsEncoderEncodeBuffer(functionType, encoder, buffer, index);
        } else {
            static Class<MTIFunctionArgumentEncoding> SIMDValueEncoder;
            static dispatch_once_t onceToken;
            dispatch_once(&onceToken, ^{
                Class encoderClass = NSClassFromString(@"MTISIMDArgumentEncoder");
                if ([encoderClass conformsToProtocol:@protocol(MTIFunctionArgumentEncoding)]) {
                    SIMDValueEncoder = encoderClass;
                }
            });
            if (SIMDValueEncoder) {
                MTIFunctionArgumentEncodingProxyImplementation *proxy = [[MTIFunctionArgumentEncodingProxyImplementation alloc] initWithEncoder:encoder functionType:functionType argument:binding];
                NSError *encoderError;
                [SIMDValueEncoder encodeValue:value argument:binding proxy:proxy error:&encoderError];
                NSError *error = encoderError ?: proxy.error;
                if (error) {
                    if (inOutError != nil) {
                        *inOutError = error;
                    }
                    return NO;
                }
                if (!proxy.used) {
                    [proxy invalidate];
                    if (inOutError != nil) {
                        *inOutError = MTIErrorCreate(MTIErrorUnsupportedParameterType, (@{@"Argument": binding, @"Value": value}));
                    }
                    return NO;
                }
            } else {
                if (inOutError != nil) {
                    *inOutError = MTIErrorCreate(MTIErrorUnsupportedParameterType, (@{@"Argument": binding, @"Value": value}));
                }
                return NO;
            }
        }
    }

    return YES;
}
@end
