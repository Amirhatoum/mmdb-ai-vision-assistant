
import {
  Component,
  ElementRef,
  ViewChild,
  OnDestroy
} from '@angular/core';

@Component({
  selector: 'app-camera',
  standalone: true,
  templateUrl: './camera.html',
  styleUrl: './camera.scss'
})
export class Camera implements OnDestroy {

  @ViewChild('videoElement')
  videoElement!: ElementRef<HTMLVideoElement>;

  stream: MediaStream | null = null;
  isCameraOn = false;
  errorMessage = '';

  async startCamera() {
    try {
      this.errorMessage = '';

      this.stream =
        await navigator.mediaDevices.getUserMedia({
          video: true,
          audio: false
        });

      this.videoElement.nativeElement.srcObject =
        this.stream;

      await this.videoElement.nativeElement.play();

      this.isCameraOn = true;

    } catch (error) {
      console.error('Camera error:', error);

      this.stopCamera();

      this.errorMessage =
        'Unable to access camera. Check permissions.';
    }
  }

  stopCamera() {
    if (this.stream) {
      this.stream.getTracks().forEach(track => track.stop());
      this.stream = null;
    }

    if (this.videoElement?.nativeElement) {
      this.videoElement.nativeElement.srcObject = null;
    }

    this.isCameraOn = false;
  }

  ngOnDestroy() {
    this.stopCamera();
  }
}
