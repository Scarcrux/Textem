// Built on the host for the Sequoia guest. Never emit recognized text.
#import <Cocoa/Cocoa.h>
#import <Vision/Vision.h>

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2) return 70;
        BOOL desktop = !strcmp(argv[1], "overview");
        NSData *data = desktop ? NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile :
            [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        if (!data.length) return 70;
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithData:data options:@{}];
        VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
        NSError *error = nil;
        if (![handler performRequests:@[request] error:&error]) {
            fprintf(stderr, "preview: Vision error %s %ld\n", error.domain.UTF8String, (long)error.code);
            return 70;
        }
        BOOL cover = NO, canary = NO, spaces = NO;
        for (VNRecognizedTextObservation *line in request.results) {
            NSString *text = [line topCandidates:1].firstObject.string.lowercaseString;
            if ([text containsString:@"pineapple"]) canary = YES;
            if (line.boundingBox.origin.y > 0.70 && [text hasPrefix:@"desktop"]) spaces = YES;
            if ([text containsString:@"textem is locked"]) cover = YES;
        }
        if (desktop && !spaces) {
            fprintf(stderr, "preview: missing Mission Control Desktop label in Spaces bar\n");
            return 70;
        }
        if (canary) return 1;
        if (!cover) fprintf(stderr, "preview: neither marker detected in %lu lines\n",
                            (unsigned long)request.results.count);
        return cover ? 0 : 70;
    }
}
